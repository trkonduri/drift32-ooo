#include "Vcore.h"
#if VM_TRACE
#include "verilated_vcd_c.h"
#endif
#include <array>
#include <cstdint>
#include <cstdlib>
#include <fstream>
#include <iostream>
#include <string>

// The harness owns unified RAM; read ports are combinational. CLI:
// Vcore [key_sequence [rom.bin [activity.tcl [--region]]]]
struct Activity {
    unsigned high[96]{}, changes[96]{}, prev[3]{};
    unsigned n = 0;
    void sample(const Vcore &cpu) {
        unsigned v[] = {cpu.ins, cpu.ins1, cpu.data};
        for (unsigned i=0;i<96;i++) {
            high[i]+=(v[i/32]>>(i%32))&1;
            if (n) changes[i]+=((prev[i/32]^v[i/32])>>(i%32))&1;
        }
        for(int j=0;j<3;j++) prev[j]=v[j];
        n++;
    }
    bool save(const char *path) const {
        if(n<2) return false;
        std::ofstream out(path);
        const char *signals[]={"ins","ins1","data"};
        for(unsigned i=0;i<96;i++)
            out<<"set_power_activity -input_ports [get_ports {"<<signals[i/32]
               <<"["<<i%32<<"]}] -activity "<<double(changes[i])/(n-1)
               <<" -duty "<<double(high[i])/n<<"\n";
        return out.good();
    }
};

int main(int argc,char **argv) {
    std::array<uint32_t,16384> ram{};
    std::ifstream rom(argc>2?argv[2]:"game.bin",std::ios::binary);
    if(!rom || !rom.read((char*)ram.data(),65536).gcount() || rom.peek()!=EOF)
        return 2;
#if VM_TRACE
    Verilated::traceEverOn(true);
    VerilatedVcdC waves;
    uint64_t stamp=0, half_edges=0;
    const char *freq=std::getenv("VCD_MHZ");
    const unsigned mhz=freq ? std::stoul(freq) : 1000;
    if(!mhz || mhz>500000) return 7;
    auto advance=[&] { stamp=(++half_edges*500000ULL+mhz/2)/mhz; };
#endif
    Vcore cpu;
#if VM_TRACE
    cpu.trace(&waves,99);
    waves.set_time_resolution("1ps");
    const char *wave_path=std::getenv("VCD_OUT");
    waves.open(wave_path && *wave_path ? wave_path : "cache.vcd");
    std::ofstream samples("build45/samples.txt");
#endif
    auto tick=[&] {
#if VM_TRACE
        waves.dump(stamp);
#endif
        cpu.clk=1;cpu.eval();
#if VM_TRACE
        advance();
        waves.dump(stamp);
        advance();
#endif
        cpu.clk=0;cpu.eval();
    };
    cpu.reset=1; cpu.eval(); tick(); cpu.reset=0;
    const bool trace=std::getenv("TRACE")!=nullptr;
    const bool region=argc>4 && std::string(argv[4])=="--region";
    bool measuring=!region, finished=false;
    std::string keys=argc>1?argv[1]:"";
    size_t index=0;
    Activity activity;
    unsigned cycles=0,retired=0,wide=0,redirects=0,full=0,l1=0,l2=0,misses=0;
    auto fetch=[&](uint32_t p){return p<65536 ? ram[p/4] : 0u;};
    for(unsigned step=1;step<=10000000;step++) {
        cpu.ins=fetch(cpu.pc);
        cpu.ins1=fetch(cpu.pc+4);
        cpu.ins2=fetch(cpu.pc+8);
        cpu.ins3=fetch(cpu.pc+12);
        cpu.ins4=fetch(cpu.pc+16);
        cpu.data=0;
        cpu.eval();
        if(cpu.trap) {
#if VM_TRACE
            waves.dump(stamp);
            waves.close();
#endif
            if(cpu.wb_ins!=0x00100073) {
                std::cerr<<"Trap at PC "<<std::hex<<cpu.wb_pc<<" ins "<<cpu.wb_ins<<"\n";
                return 1;
            }
            if(region && !finished) return 5;
            if(argc>3 && !activity.save(argv[3])) return 4;
            std::cerr<<retired<<" instructions, "<<cycles<<" cycles, IPC "
                     <<(cycles ? double(retired)/cycles : 0)<<", wide "<<wide
                     <<", redirects "<<redirects<<", ROB full "<<full<<", L1 "<<l1<<", L2 "<<l2<<", misses "<<misses<<"\n";
            return 0;
        }
        unsigned addr=cpu.addr;
        if(cpu.mem_read) {
            if(addr==65540) {
                char c;
                if(argc>1) {
                    if(index==keys.size()) return 3;
                    c=keys[index++];
                } else if(!(std::cin>>c)) return 3;
                cpu.data=static_cast<unsigned char>(c);
            } else if(addr<65536) cpu.data=ram[addr/4];
            else return 6;
            cpu.eval();
        }
#if VM_TRACE
        samples<<step<<" "<<unsigned(cpu.issue)<<" "<<cpu.ipm<<" "<<unsigned(cpu.l1_hit)
               <<" "<<unsigned(cpu.l2_hit)<<" "<<unsigned(cpu.miss)<<" "<<unsigned(cpu.mem_read)
               <<" "<<cpu.addr<<" "<<unsigned(cpu.we)<<" "
               <<unsigned(cpu.retire+cpu.retire1+cpu.retire2+cpu.retire3+cpu.retire4)
               <<" "<<unsigned(cpu.count)<<" "<<cpu.data<<" "<<cpu.wd<<"\n";
#endif
        if(cpu.we) {
            if(addr==65536) std::cout<<char(cpu.wd)<<std::flush;
            else if(addr<65536) {
                auto &word=ram[addr/4];
                for(unsigned i=0;i<4;i++) if(cpu.we&(1u<<i)) {
                    unsigned mask=255u<<(8*i);
                    word=(word&~mask)|(cpu.wd&mask);
                }
            } else return 6;
        }
        if(trace) {
            uint32_t ips[]={cpu.ip0,cpu.ip1,cpu.ipm,cpu.ip2,cpu.ip3,cpu.ip4};
            unsigned masks[]={1,2,4,8,16,32};
            for(int j=0;j<6;j++) if(cpu.issue&masks[j])
                std::cerr<<"I "<<step<<" "<<j<<" "<<ips[j]<<"\n";
            if(cpu.we) std::cerr<<"S "<<step<<" "<<addr<<" "<<cpu.wd<<" "<<unsigned(cpu.we)<<"\n";
            if(cpu.mem_read) std::cerr<<"L "<<step<<" "<<addr<<" "<<cpu.data<<"\n";
        }
        // For ROI mode, count instruction slots in order even when a marker
        // shares a bundle. Time and activity cover [start edge, end edge).
        unsigned in_bundle=0;
        std::array<unsigned,5> retires={unsigned(cpu.retire),unsigned(cpu.retire1),
            unsigned(cpu.retire2),unsigned(cpu.retire3),unsigned(cpu.retire4)};
        std::array<uint32_t,5> wb_ins={cpu.wb_ins,cpu.wb_ins1,cpu.wb_ins2,cpu.wb_ins3,cpu.wb_ins4};
        std::array<uint32_t,5> wb_pc={cpu.wb_pc,cpu.wb_pc1,cpu.wb_pc2,cpu.wb_pc3,cpu.wb_pc4};
        std::array<uint32_t,5> wb_rd={cpu.wb_rd,cpu.wb_rd1,cpu.wb_rd2,cpu.wb_rd3,cpu.wb_rd4};
        std::array<uint32_t,5> wb_val={cpu.wb_val,cpu.wb_val1,cpu.wb_val2,cpu.wb_val3,cpu.wb_val4};
        for(unsigned j=0;j<5;j++) if(retires[j]) {
            uint32_t i=wb_ins[j];
            if(trace) std::cerr<<"R "<<step<<" "<<wb_pc[j]
                               <<" "<<wb_rd[j]<<" "<<wb_val[j]<<"\n";
            if(region && i==0x12300013) {
                if(measuring || finished) return 5;
                measuring=true;
            } else if(region && i==0x45600013) {
                if(!measuring) return 5;
                measuring=false; finished=true;
            } else if(measuring) {
                ++retired; ++in_bundle;
            }
        }
        wide+=in_bundle>=5;
        if(measuring) {
            if(argc>3) activity.sample(cpu);
            cycles++; redirects+=cpu.redirect; full+=cpu.full; l1+=cpu.l1_hit; l2+=cpu.l2_hit; misses+=cpu.miss;
        }
        tick();
    }
    std::cerr<<"Timeout at "<<cpu.pc<<"\n";
    return 7;
}
