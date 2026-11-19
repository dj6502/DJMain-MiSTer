derive_pll_clocks
derive_clock_uncertainty

# core specific constraints

# The registers inside the CPU (TG68), and the registers of djmain_main that
# are not inside it.
#
# Note: register names are the full hierarchical path, so the CPU's own
# registers also read as "emu|djmain_main:djmain|TG68KdotC_Kernel:cpu|..." --
# which means {*djmain_main*} matches inside the CPU as well. If the
# "CPU -> djmain_main is two clocks" rule below used it directly, the later
# rule would win and bind the CPU's internals to two clocks too, undoing the
# four-clock relaxation (the register file cannot meet two clocks). The set
# below therefore has the CPU's registers subtracted out.
set cpu_regs  [get_registers {*TG68KdotC_Kernel*}]
set main_regs [remove_from_collection [get_registers {*djmain_main*}] $cpu_regs]

# The 68020 core (TG68) only changes state while clkena_in is 1, and
# djmain_main's cpu_ce rises at most once every CPU_DIV_FAST (= 4) clocks (fast
# boot; normally CPU_DIV = 6), so paths inside the CPU need not settle in one
# clock.
set_multicycle_path -setup -end 4 -from $cpu_regs -to $cpu_regs
set_multicycle_path -hold  -end 3 -from $cpu_regs -to $cpu_regs

# The path from the CPU putting out an address to the registers written on the
# strength of it. The bus control in djmain_main enters BS_SETTLE on the clock
# where the CPU's outputs change (E0), BS_IDLE on E1, and BS_FAST on E2. The
# address is decoded inside BS_IDLE, so the write always happens on E2 -- two
# clocks are available. BS_SETTLE touches nothing but bstate, so no register
# changes on E1 as a function of the address.
set_multicycle_path -setup -end 2 -from $cpu_regs -to $main_regs
set_multicycle_path -hold  -end 1 -from $cpu_regs -to $main_regs

# The turntable, which does a difference and a 16-bit multiply and add in one
# clock. Its input updates rarely (per USB report, or every 65536 clocks) and
# the internal last / acc only change when the CPU reads it (one bus cycle, so
# four clocks or more). One clock of settling is therefore not required.
set_multicycle_path -setup -end 4 \
  -from [get_registers {*emu|dial0* *emu|dial1* *djmain_main*|tt_sel* *turntable*|last* *turntable*|acc*}] \
  -to   [get_registers {*turntable*}]
set_multicycle_path -hold  -end 3 \
  -from [get_registers {*emu|dial0* *emu|dial1* *djmain_main*|tt_sel* *turntable*|last* *turntable*|acc*}] \
  -to   [get_registers {*turntable*}]

# The K054539. Between the channel number ch changing and rvol / lvol being
# written there are two states, ST_CH_BEGIN and ST_LOAD, so two clocks are
# available.
set_multicycle_path -setup -end 2 \
  -from [get_registers {*k054539*|ch*}] -to [get_registers {*k054539*}]
set_multicycle_path -hold  -end 1 \
  -from [get_registers {*k054539*|ch*}] -to [get_registers {*k054539*}]

# Hq2x, the MiSTer-side line doubler. Every register inside it is gated by
# clk_en, and pixels arrive at 16MHz against a 96MHz clock, so one clock of
# settling is not required.
set_multicycle_path -setup -end 2 \
  -from [get_registers {*Hq2x*}] -to [get_registers {*Hq2x*}]
set_multicycle_path -hold  -end 1 \
  -from [get_registers {*Hq2x*}] -to [get_registers {*Hq2x*}]

# ---------------------------------------------------------------------------
# The SDRAM interface
#
# Do not remove these constraints. Without them, Quartus places the SDRAM data
# lines without any regard for their delay; on some builds particular lines
# arrive late and the SDRAM latches the previous word's value (on hardware,
# single bits read one word out). Whether it happens changes from one build to
# the next.
#
# SDRAM_CLK is driven by an altddio_out as the inverse of the internal clock.
# ---------------------------------------------------------------------------
create_generated_clock -name SDRAM_CLK -source \
  [get_pins {emu|pll|pll_inst|altera_pll_i|general[0].gpll~PLL_OUTPUT_COUNTER|divclk}] \
  -invert [get_ports SDRAM_CLK]

# The output side: values that allow for the board traces and the SDRAM's own
# setup and hold.
set_output_delay -max -clock SDRAM_CLK  1.5 [get_ports {SDRAM_A[*] SDRAM_BA[*] SDRAM_DQ[*] SDRAM_DQML SDRAM_DQMH SDRAM_nCS SDRAM_nWE SDRAM_nRAS SDRAM_nCAS SDRAM_CKE}]
set_output_delay -min -clock SDRAM_CLK -0.8 [get_ports {SDRAM_A[*] SDRAM_BA[*] SDRAM_DQ[*] SDRAM_DQML SDRAM_DQMH SDRAM_nCS SDRAM_nWE SDRAM_nRAS SDRAM_nCAS SDRAM_CKE}]

# The input side: how many ns after the clock the SDRAM puts out data
set_input_delay -max -clock SDRAM_CLK 6.0 [get_ports {SDRAM_DQ[*]}]
set_input_delay -min -clock SDRAM_CLK 3.0 [get_ports {SDRAM_DQ[*]}]

# On a read, what the SDRAM puts out on a clock edge is captured on the
# internal clock after that -- the controller waits CAS latency plus one clock
# before taking it. One clock of settling is not required, so the constraint is
# written as two.
set_multicycle_path -setup -end 2 \
  -from [get_clocks {SDRAM_CLK}] \
  -to [get_clocks {emu|pll|pll_inst|altera_pll_i|general[0].gpll~PLL_OUTPUT_COUNTER|divclk}]
set_multicycle_path -hold  -end 1 \
  -from [get_clocks {SDRAM_CLK}] \
  -to [get_clocks {emu|pll|pll_inst|altera_pll_i|general[0].gpll~PLL_OUTPUT_COUNTER|divclk}]

# The address, bank and byte mask are driven one clock before the SDRAM takes
# the command (rtl/sdram.vhd). The SDRAM only looks at the address at the
# moment of the command, so driving it early buys an extra clock for the lines
# to settle.
#
# Without this the margin is only half a period (5.208ns) and some of the
# SDRAM_A lines do not make it: the row address is corrupted and reads return
# data from the wrong row. A sequential read test barely changes the address
# and can still pass, so only scattered accesses break.
set_multicycle_path -setup -end 2 \
  -to [get_ports {SDRAM_A[*] SDRAM_BA[*] SDRAM_DQMH SDRAM_DQML}]
set_multicycle_path -hold  -end 1 \
  -to [get_ports {SDRAM_A[*] SDRAM_BA[*] SDRAM_DQMH SDRAM_DQML}]

# Which file hps_io is downloading. The HPS sets it before a download starts
# and it does not move while the download runs, so the path from it into the
# SDRAM address mux never has to settle within one 96MHz clock. Left as a
# single-cycle path it fails by a few hundred picoseconds on some placements
# and passes on others, which is noise, not a design fault.
set_false_path -from [get_registers {*hps_io:hps_io|ioctl_index*}] -to [get_registers {*sdram:sdram|*}]
