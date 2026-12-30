//============================================================================
//  Konami DJMain (beatmania) - MiSTer top level
//
//  The core itself is the VHDL under rtl/ (djmain_main); this file is only the
//  glue that attaches it to the MiSTer framework. Quartus handles mixed VHDL
//  and SystemVerilog directly.
//
//  There is a single 96MHz clock. The 16MHz pixel rate, the 16MHz CPU and the
//  48kHz sound rate are all made with clock enables.
//
//  Copyright (C) 2026 DJ 6502
//
//  This program is free software; you can redistribute it and/or modify it
//  under the terms of the GNU General Public License as published by the Free
//  Software Foundation; either version 2 of the License, or (at your option)
//  any later version. See the LICENSE file for details.
//============================================================================

module emu
(
	`include "sys/emu_ports.vh"
);

///////// pins this core does not use /////////
assign ADC_BUS  = 'Z;
assign USER_OUT = '1;
assign {UART_RTS, UART_TXD, UART_DTR} = 0;
assign {SD_SCK, SD_MOSI, SD_CS} = 'Z;
assign {DDRAM_CLK, DDRAM_BURSTCNT, DDRAM_ADDR, DDRAM_DIN, DDRAM_BE, DDRAM_RD, DDRAM_WE} = '0;

assign VGA_F1        = 0;
assign VGA_SCALER    = 0;
assign VGA_DISABLE   = 0;
assign HDMI_FREEZE   = 0;
assign HDMI_BLACKOUT = 0;
assign HDMI_BOB_DEINT= 0;
assign AUDIO_S       = 1;      // signed
assign AUDIO_MIX     = 0;
assign LED_DISK      = 0;
assign LED_POWER     = 0;
assign BUTTONS       = 0;
assign LED_USER      = ioctl_download | sd_rd[0];

// The real cabinet has a 4:3 CRT
wire [1:0] ar = status[122:121];
assign VIDEO_ARX = (!ar) ? 12'd4 : (ar - 1'd1);
assign VIDEO_ARY = (!ar) ? 12'd3 : 12'd0;

//============================================================================
// OSD
//============================================================================
// Build timestamp, shown in the version line of the OSD.
`include "core_id.vh"

// Two levels of debug build.
//
//   DJMAIN_DEBUG_LIGHT  the SD dump path and the history rings, and nothing
//                       that shows on screen. Meant to be played on: it is
//                       what catches a fault that only turns up after an hour
//                       of playing, without paying for the overlay. When it
//                       freezes, open the OSD (the CPU stops where it is)
//                       and take a Dump work RAM.
//   DJMAIN_DEBUG        all of the above plus the on-screen bit display, the
//                       ROM read-back check and the OSD knobs (cache, CAS,
//                       CPU speed, halt, clock phase).
//
// Full implies light, so only one of them has to be defined in DJMain.qsf.
`ifdef DJMAIN_DEBUG
`define DJMAIN_DEBUG_LIGHT
`endif

localparam CONF_STR = {
	"DJMain;;",
	// The MRA's DIP switches reach the core on ioctl index 254 (see "DIP
	// switches" below).
	//
	// The build timestamp goes at the very top, because scrolling down to the
	// version line to read it is a nuisance.
	"-,Ver ",`CORE_ID_STR,";",
	"-;",
	"S0,IMGCHD,Mount Disk;",
`ifdef DJMAIN_DEBUG_LIGHT
	"S1,BIN,Debug dump;",
`endif
	"-;",
	"O[122:121],Aspect ratio,Original,Full Screen,[ARC1],[ARC2];",
	"O[51:49],Scandoubler Fx,None,HQ2x,CRT 25%,CRT 50%,CRT 75%;",
	"-;",
	"O[55:52],Turntable speed,4/s,2/s,3/s,6/s,8/s,12/s;",
	"O[57],Turntable accel,Off,On;",
	"O[58],Turntable invert,Off,On;",
	"-;",
	"O[66:65],Pad1,Joy1,Joy2,Joy3,Joy4;",
	// Pad2 lists Joy2 first so that the default -- which is always the first
	// entry, value zero -- is Joy2 and not the same pad as Pad1.
	"O[68:67],Pad2,Joy2,Joy1,Joy3,Joy4;",
	"O[64],Turntable first step,8 units,1 notch;",
	"-;",
	"O[40],Fast boot,Off,On;",
	"O[61:60],CPU speed,16MHz,8MHz,4MHz;",
	"O[71:69],Bus cycle,4clk,3clk,5clk,6clk,Off;",
	// Listed must stay value 1: a setting saved as the older Off/On item
	// stores On as 1.
	"O[73:72],Judgement window,Off,Listed,Wide All;",
	"H0O[75:74],GREAT extra,+0,+1,+2,+3;",
`ifdef DJMAIN_DEBUG
	"O[41],Debug overlay,Off,On;",
	"O[42],Instruction cache,On,Off;",
	"O[43],SDRAM CAS,2,3;",
	"O[45:44],CPU speed,Normal,1/2,1/4;",
	"O[46],SDRAM users,All,CPU only;",
	"O[59],CPU,Run,Halt;",
	"O[47],SDRAM clock phase,180,0;",
`endif
`ifdef DJMAIN_DEBUG_LIGHT
	"T[48],Dump work RAM;",
	"-;",
`endif
	"DIP;",
	"-;",
	"T[0],Reset;",
	"R[0],Reset and close OSD;",
	// Pop'n Music runs on the same board but has nine buttons and no
	// turntable or start button. Its buttons 6 to 9 are added at the end so
	// that mappings already saved for the beatmania titles keep working.
	"J1,Key 1,Key 2,Key 3,Key 4,Key 5,Start,Coin,Test,Effect,Key 6,Key 7,Key 8,Key 9;",
	// Test has no default button, so a stray press cannot drop into test mode.
	"jn,A,B,X,Y,L,Start,Select,-,R;",
	"V,v",`CORE_ID_STR
};

//============================================================================
// clocks
//============================================================================
wire clk_96, pll_locked;
pll pll
(
	.refclk   (CLK_50M),
	.rst      (0),
	.outclk_0 (clk_96),
	.locked   (pll_locked)
);

// Only a ROM transfer resets the core. The HPS resends the DIP switches
// (ioctl index 254) every time one is changed in the OSD; treating that as a
// download would restart the game on every DIP change. Resetting after a DIP
// change is the user's call, from the OSD.
wire rom_download = ioctl_download && (ioctl_index != 8'd254);

wire reset = RESET | status[0] | buttons[1] | rom_download | ~pll_locked
             | ~sdram_ready | verifying;

//============================================================================
// HPS
//============================================================================
wire [127:0] status;
wire   [1:0] buttons;
wire         forced_scandoubler;
wire  [21:0] gamma_bus;

wire         ioctl_download;
wire         ioctl_wr;
wire  [26:0] ioctl_addr;
wire  [15:0] ioctl_dout;   // 16 bits, since hps_io has WIDE=1
wire  [15:0] ioctl_index;
reg   [7:0] game_type = 0;   // flags from the MRA; see popn / map_swap

// MiSTer hands the core its pads by the order the OS found them, and a keyboard
// counts as one of them, so which physical pad ends up as 1P is not something
// the player controls. It never sends the core a name for any of them either.
// So four pads are taken in and the OSD picks which two the game sees.
wire  [31:0] jr0, jr1, jr2, jr3;
wire  [15:0] jra0, jra1, jra2, jra3;
wire   [8:0] spr0, spr1, spr2, spr3;

wire   [1:0] pad1 = status[66:65];
wire   [1:0] pad2 = status[68:67];
wire  [31:0] joy0 = (pad1 == 2'd1) ? jr1 : (pad1 == 2'd2) ? jr2 : (pad1 == 2'd3) ? jr3 : jr0;
wire  [31:0] joy1 = (pad2 == 2'd1) ? jr0 : (pad2 == 2'd2) ? jr2 : (pad2 == 2'd3) ? jr3 : jr1;
wire  [15:0] joy0_ana = (pad1 == 2'd1) ? jra1 : (pad1 == 2'd2) ? jra2 : (pad1 == 2'd3) ? jra3 : jra0;
wire  [15:0] joy1_ana = (pad2 == 2'd1) ? jra0 : (pad2 == 2'd2) ? jra2 : (pad2 == 2'd3) ? jra3 : jra1;
wire   [8:0] spin0 = (pad1 == 2'd1) ? spr1 : (pad1 == 2'd2) ? spr2 : (pad1 == 2'd3) ? spr3 : spr0;
wire  [8:0] spin1 = (pad2 == 2'd1) ? spr0 : (pad2 == 2'd2) ? spr2 : (pad2 == 2'd3) ? spr3 : spr1;
wire  [24:0] ps2_mouse;
wire  [10:0] ps2_key;

// slot 0 = the game disk, slot 1 = the debug dump
wire  [31:0] sd_lba[2];
wire   [1:0] sd_rd, sd_wr, sd_ack;
wire  [12:0] sd_buff_addr;
// Blocks per transfer minus 1: one 512-byte block at a time, so 0. Left
// unconnected it returns an undefined value to the HPS, so drive it.
wire   [5:0] sd_blk_cnt[2];
assign sd_blk_cnt[0] = 6'd0;
assign sd_blk_cnt[1] = 6'd0;
wire  [15:0] sd_buff_dout, sd_buff_din[2];
wire         sd_buff_wr;
wire   [1:0] img_mounted;
wire         img_readonly;
wire  [63:0] img_size;

hps_io #(.CONF_STR(CONF_STR), .VDNUM(2), .WIDE(1), .BLKSZ(2)) hps_io
(
	.clk_sys(clk_96),
	.HPS_BUS(HPS_BUS),
	.EXT_BUS(),

	.buttons(buttons),
	.status(status),
	.status_menumask({15'd0, status[73:72] != 2'd2}),
	.forced_scandoubler(forced_scandoubler),
	.gamma_bus(gamma_bus),

	.ioctl_download(ioctl_download),
	.ioctl_wr(ioctl_wr),
	.ioctl_addr(ioctl_addr),
	.ioctl_dout(ioctl_dout),
	.ioctl_index(ioctl_index),
	.ioctl_wait(ioctl_wait),

	.sd_lba(sd_lba),
	.sd_blk_cnt(sd_blk_cnt),
	.sd_rd(sd_rd),
	.sd_wr(sd_wr),
	.sd_ack(sd_ack),
	.sd_buff_addr(sd_buff_addr),
	.sd_buff_dout(sd_buff_dout),
	.sd_buff_din(sd_buff_din),
	.sd_buff_wr(sd_buff_wr),
	.img_mounted(img_mounted),
	.img_readonly(img_readonly),
	.img_size(img_size),

	.joystick_0(jr0),
	.joystick_1(jr1),
	.joystick_2(jr2),
	.joystick_3(jr3),
	.joystick_l_analog_0(jra0),
	.joystick_l_analog_1(jra1),
	.joystick_l_analog_2(jra2),
	.joystick_l_analog_3(jra3),
	.spinner_0(spr0),
	.spinner_1(spr1),
	.spinner_2(spr2),
	.spinner_3(spr3),
	.ps2_mouse(ps2_mouse),
	.ps2_key(ps2_key)
);

//============================================================================
// Keyboard
//
// MiSTer's button mapping holds four directions plus nine buttons, and
// anything beyond that never appears in the list. Effect took the slot the
// service coin had, so the service coin is on the keyboard only.
//   E ... effect (also on the joystick)
//   9 ... service coin
//   1 ... 1P start (also on the joystick)
//   2 ... 2P start (2P needs a second joystick assigned to be pressable at
//         all, so it is on the keyboard too)
//
// ps2_key[9] is press/release, and bit 10 is a "new report arrived" flag that
// toggles at intervals even while a key is held. So only sample when it
// differs from the previous value.
//============================================================================
reg key_effect = 0, key_service = 0, key_start1 = 0, key_start2 = 0;
always @(posedge clk_96) begin
	reg old_tog = 0;
	old_tog <= ps2_key[10];
	if (old_tog != ps2_key[10]) begin
		case (ps2_key[8:0])
			9'h024: key_effect  <= ps2_key[9];   // E
			9'h046: key_service <= ps2_key[9];   // 9
			9'h016: key_start1  <= ps2_key[9];   // 1
			9'h01e: key_start2  <= ps2_key[9];   // 2
			default: ;
		endcase
	end
end

assign sd_buff_din[0] = 16'd0;    // the game disk is never written
assign sd_wr[0] = 1'b0;
assign sd_rd[1] = 1'b0;           // the debug slot is write-only

//============================================================================
// DIP switches
//
// The MRA's <switches> arrive through ioctl index 254 as three bytes:
// DSW1, DSW2, DSW3 in that order.
//============================================================================
reg [7:0] sw[8];
always @(posedge clk_96) begin
	// With WIDE=1 two bytes arrive at a time and ioctl_addr steps by 2
	if (ioctl_wr && (ioctl_index == 254) && !ioctl_addr[24:3]) begin
		sw[{ioctl_addr[2:1], 1'b0}] <= ioctl_dout[7:0];
		sw[{ioctl_addr[2:1], 1'b1}] <= ioctl_dout[15:8];
	end
end

//============================================================================
// Loading the ROMs
//
// The binary the MRA assembles arrives on ioctl index 0. Its layout must match
// the BASE_* constants in rtl/djmain_main.vhd:
//   0x000000  program ROM   1MB
//   0x100000  sprite ROM    2MB
//   0x800000  tile ROM      2MB
//   0x1000000 wave RAM (filled from the disk at run time; there is no ROM)
//
// Index 1 is the CRC32 of raw sector 0 of the expected disk (4 bytes,
// big-endian).
//============================================================================
reg  [24:0] rom_addr;
reg  [15:0] rom_data;
reg         rom_req;         // write request to SDRAM; held until acked
reg  [31:0] disk_crc;
// Index 4 is the address of the power-on memory test (4 bytes, big-endian),
// skipped while Fast boot is on. See post_skip in djmain_main.
reg  [31:0] post_skip = 0;

// The 256-bit ATA user password input, received on ioctl index 3 (32 bytes).
// Valid only once exactly 32 bytes have arrived. The core holds no password
// value of its own.
reg [255:0] ata_key;
reg   [4:0] key_n;      // words received
reg         key_over;   // more than 32 bytes arrived
reg         ioctl_dl_d;   // ioctl_download a clock ago, to catch the start of any load
wire        key_valid = (key_n == 5'd16) && !key_over;
`ifdef DJMAIN_DEBUG
reg  [15:0] rom_w0, rom_w1;   // the first two words written to SDRAM, to check the ordering
`endif

//----------------------------------------------------------------------------
// Buffer for the incoming transfer
//
// A write to SDRAM takes 7 clocks (73ns) per word. ioctl_wait does hold the
// HPS off, but it checks in batches rather than per word, so the backpressure
// can arrive too late and a word be dropped. A dropped word corrupts the ROM
// and the CPU stops on an exception.
//
// So a 512-word buffer sits in between, and the HPS is held off as it fills.
// The overflow count (n_lost) goes into the debug dump: anything but 0 means
// the buffer is too small.
//----------------------------------------------------------------------------
reg  [15:0] fifo[512];
reg   [9:0] fifo_wp = 0, fifo_rp = 0;
reg  [15:0] fifo_q;
reg         fifo_qv = 0;   // is fifo_q valid for the current read pointer
wire  [9:0] fifo_cnt = fifo_wp - fifo_rp;
wire        fifo_empty = (fifo_wp == fifo_rp);

reg  [31:0] n_word = 0;      // words written to SDRAM
reg  [31:0] n_lost = 0;      // words dropped on overflow
reg  [31:0] w_sum  = 0;      // sum of every word written in the transfer

reg         dl_d = 0;
reg         dl_done = 0;   // has a ROM transfer completed at least once
wire        dl_start = rom_download & ~dl_d;   // first clock of a ROM transfer
// Index into the core's debug log ports while the dump walks them
reg   [4:0] k_idx = 0;
//----------------------------------------------------------------------------
// Everything below is debug-only and is synthesised only when DJMAIN_DEBUG is
// defined. The definition is the VERILOG_MACRO line in DJMain.qsf, commented
// out by default.
//----------------------------------------------------------------------------
`ifdef DJMAIN_DEBUG
reg  [31:0] r_sum  = 0;      // sum of the words read back, to compare with w_sum
reg         verifying = 0;   // high while reading back and dumping
reg  [31:0] runt = 0;         // clocks since the core started running

reg         verified  = 0;
reg         pass2     = 0;   // second pass of the read-back check
reg  [24:0] v_addr = 0;
reg         v_alt  = 0;   // pass 2: a throwaway read to move the high address bits
// Only the second half of pass 2 (LBA 864 onwards) gets the throwaway read.
// Comparing the halves says in one run whether the core corrupted the data or
// whether moving the high address bits is what breaks it.
wire        alt_on = pass2 && (d_lba >= 32'd864);
reg         v_req = 0;
`endif

//----------------------------------------------------------------------------
// From here down is the light half: the SD dump path and the history rings.
// Full debug switches this on too.
//----------------------------------------------------------------------------
`ifdef DJMAIN_DEBUG_LIGHT
reg         mnt_d = 0;

// the debug dump
reg  [15:0] dbgbuf[256];     // one block handed to the HPS (512 bytes)
reg   [7:0] d_idx = 0;
reg  [31:0] d_lba = 0;
reg         d_wr  = 0;
reg   [2:0] d_st  = 0;
reg  [31:0] v_data = 0;   // holds a 32-bit read while it is written out one word at a time
reg         dbg_mounted = 0;

// dumping work RAM
reg  [14:0] w_addr = 0;
reg         w_rd   = 0;
reg   [2:0] b_st   = 0;
reg   [7:0] b_blk  = 0;
reg         b_run  = 0;
reg         dump2_d = 0;
reg  [31:0] b_base = 0;
reg  [31:0] tick = 0;
reg   [1:0] shot = 0;
reg         img_m_d2 = 0;
// The CPU's clock enables, which is not the same as instructions: one
// instruction takes several. djmain_main gates dbg_ce with nReset, so this
// does stop while the CPU is held in reset, and a rising count is fair
// evidence that the CPU is running. Two dumps give the rate, which is what
// tells the CPU speed settings apart.
reg  [31:0] cpu_cnt = 0;
reg  [31:0] wr_cnt = 0;      // writes the CPU made to work RAM
// A ring of up to 84 branch targets taken inside the interrupt handler, three
// words each (address high, address low, data). It restarts on each interrupt.
reg  [15:0] icbuf[256];
`ifdef DJMAIN_DEBUG
// Records the same transaction on both sides of the boundary, four words each
// (2 address + 2 data). Full debug only: the two rings cost enough logic to
// be worth leaving out of a build meant to be played on.
reg  [15:0] inbuf[256];   // inside: the i-cache's SDRAM port
reg  [15:0] otbuf[256];   // outside: what the SDRAM controller last did
reg   [3:0] ot_f = 0;     // we / long / use_rom / verifying
reg   [7:0] inw = 0, otw = 0;
reg   [1:0] inp = 0, otp = 0;
reg  [24:0] in_a = 0, ot_a = 0;
reg  [31:0] in_d = 0, ot_d = 0;
reg         in_pend = 0, ot_pend = 0;
`endif
reg   [7:0] icw = 0;      // words written
reg   [1:0] icp = 0;      // which of the three words
reg  [23:0] ica_l = 0;
reg  [15:0] icd_l = 0;
reg         run_d = 0, ic_pend = 0;
reg         ce_d = 0;
reg  [23:0] addr_ce = 0;
// The failure code. 0xFFFF is the blink-off value, so it is not captured.
reg  [15:0] err_code = 0;
// Freezes the fetch ring on entry to the failure blink routine (0x53E-0x59C),
// leaving the path that led there.
reg         ic_froz = 0;
// The previously fetched address, so only discontinuities (branches) are
// recorded
reg  [23:0] last_ia = 0;
// Record only while inside the interrupt handler, and stop on return to the
// idle loop at 0x1BEC. That loop branches on every instruction and would
// otherwise fill the ring.
reg         in_isr = 0;
// On every CPU step, keep the address and the value it received in a ring,
// frozen the moment it jumps somewhere it should not. Three words per entry.
reg  [15:0] bubuf[256];
reg   [7:0] buw = 0;
reg   [1:0] bup = 0;
reg         bu_pend = 0, bu_froz = 0;
reg  [23:0] bu_a = 0;
reg  [15:0] bu_d = 0;
// Records 40 steps from the moment an interrupt is taken, restarting from the
// top on each one, so what survives is the last interrupt taken. Once the CPU
// has run away the SR mask stops further interrupts, which makes that last one
// the run that went wrong.
reg   [7:0] tcnt = 0;
reg         trap_d = 0;

assign sd_lba[1]      = d_lba;
assign sd_wr[1]       = d_wr;
assign sd_buff_din[1] = dbgbuf[sd_buff_addr[7:0]];
`else
// Only the signals still referenced with the light half off, tied to a fixed
// value. Synthesis folds them as constants and the logic they fed disappears.
wire [14:0] w_addr    = 0;
wire        w_rd      = 0;
wire        b_run     = 0;
assign sd_lba[1]      = 0;
assign sd_wr[1]       = 0;
assign sd_buff_din[1] = 0;
`endif

// The same for the full half. verifying takes part in reset, so it has to
// exist in every build.
`ifndef DJMAIN_DEBUG
wire        verifying = 0;
wire        v_req     = 0;
wire [24:0] v_addr    = 0;
wire        v_alt     = 0;
`endif

// When it is safe to start dumping. Full debug waits for the ROM read-back
// check to pass; the light half has no such check, so it waits for the
// transfer to finish instead.
`ifdef DJMAIN_DEBUG
wire        dump_ready = verified;
`else
wire        dump_ready = dl_done && !rom_download;
`endif

// Hold the HPS off once the buffer is over half full, and until the SDRAM has
// finished initialising
wire ioctl_wait = (fifo_cnt > 10'd384) | (rom_download & ~sdram_ready);

always @(posedge clk_96) begin
	// The buffer read comes out a clock late, so a separate flag says whether
	// fifo_q is valid for the current read pointer. Without it, fifo_q is
	// written to SDRAM before it has settled while the address advances
	// anyway, and the data ends up shifted against its addresses.
	fifo_q <= fifo[fifo_rp[8:0]];
	fifo_qv <= ~fifo_empty;
	if (rom_req && sd_ack_m)   fifo_qv <= 0;   // the read pointer moves, so read again
	if (dl_start) fifo_qv <= 0;
	dl_d   <= rom_download;

	if (~pll_locked) rom_req <= 0;
`ifdef DJMAIN_DEBUG
	if (~pll_locked) begin
		v_req <= 0; verifying <= 0; verified <= 0; pass2 <= 0;
	end
`endif
`ifdef DJMAIN_DEBUG_LIGHT
	if (~pll_locked) d_wr <= 0;
	if (img_mounted[1]) dbg_mounted <= 1;
`endif

	// Remember that a transfer finished. Without this, dumping starts right
	// after power-on before any ROM has arrived.
	if (dl_start) dl_done <= 0;
	if (~rom_download & dl_d) dl_done <= 1;

	// reset the counters when a transfer starts
	if (dl_start) begin
		fifo_wp <= 0; fifo_rp <= 0; rom_addr <= 0;
		n_word <= 0; n_lost <= 0; w_sum <= 0;
`ifdef DJMAIN_DEBUG
		r_sum <= 0;
		verified <= 0;
`endif
	end

	//------------------------------------------------ push into the buffer
	if (ioctl_wr && ioctl_index == 0) begin
		// The arriving 16-bit word has its low byte first. The ROM is
		// big-endian, so swap it and put the even-address byte on top.
		if (fifo_cnt < 10'd511) begin
			fifo[fifo_wp[8:0]] <= {ioctl_dout[7:0], ioctl_dout[15:8]};
			fifo_wp <= fifo_wp + 1'd1;
		end else begin
			n_lost <= n_lost + 1'd1;
		end
`ifdef DJMAIN_DEBUG
		if (ioctl_addr[26:2] == 0) begin
			if (ioctl_addr[1] == 0) rom_w0 <= {ioctl_dout[7:0], ioctl_dout[15:8]};
			else                    rom_w1 <= {ioctl_dout[7:0], ioctl_dout[15:8]};
		end
`endif
	end

	//------------------------------------------------ buffer to SDRAM
	if (!rom_req && fifo_qv && !verifying) begin
		rom_data <= fifo_q;
		rom_req  <= 1;
	end
	if (rom_req && sd_ack_m) begin
		rom_req  <= 0;
		fifo_rp  <= fifo_rp + 1'd1;
		rom_addr <= rom_addr + 25'd2;
		n_word   <= n_word + 1'd1;
		w_sum <= w_sum + rom_data;
	end

`ifdef DJMAIN_DEBUG
	//------------------------------------------------ read back and dump
	// Once the transfer is done and the buffer is empty, dump the first 64KB
	// of the program ROM straight out of SDRAM to the debug disk, so it can be
	// compared byte for byte against the program ROM image. The last block
	// holds the summary values.
	//
	// The read-back goes through the 32-bit (m_long) path, which is what the
	// instruction cache uses. Each read yields two words, so 128 blocks make
	// the first 64KB.
	//
	// Do not drop !verifying from the condition: it stays true, the state
	// machine restarts every clock, and not one block is ever written.
	//
	// The same 64KB is read twice and dumped to two places: pass 1 (LBA 600)
	// right after the transfer, pass 2 (LBA 800) after about two seconds of
	// the core running. Pass 1 against the ROM image checks the writes and
	// the read path; pass 2 against pass 1 shows whether running the core
	// changed what SDRAM returns.
	if (!rom_download && dl_done && !verified && fifo_empty && !rom_req
	    && sdram_ready && dbg_mounted && !verifying
	    && (!pass2 || runt > 32'd200000000)) begin
		verifying <= 1;
		v_addr    <= 0;
		d_lba     <= pass2 ? 32'd800 : 32'd600;
		d_idx     <= 0;
		d_st      <= alt_on ? 3'd6 : 3'd0;
		v_alt     <= 0;
	end

	if (verifying) begin
		case (d_st)
		// ---- Pass 2 only: read the tile area once before the real read, so
		//      the high row-address bits (A[11] and friends) flip every time,
		//      reproducing how the core moves addresses. Reading only the first
		//      64KB never exercises the high address lines.
		3'd6: begin
			if (!v_req) begin
				v_alt <= 1;
				v_req <= 1;
			end else if (sd_ack_m) begin
				v_req <= 0;
				v_alt <= 0;
				d_st  <= 3'd0;
			end
		end
		// ---- read one block (256 words) from SDRAM into the buffer
		3'd0: begin
			if (!v_req) begin
				v_req <= 1;
			end else if (sd_ack_m) begin
				v_req  <= 0;
				v_data <= sd_dout_m;
				d_st   <= 3'd4;
			end
		end
		// ---- Write the high and low halves of the 32-bit read one word per
		//      clock. Writing both at once keeps the buffer out of block RAM.
		3'd4: begin
			dbgbuf[d_idx] <= v_data[31:16];
			r_sum <= r_sum + v_data[31:16];
			d_idx <= d_idx + 1'd1;
			d_st  <= 3'd5;
		end
		3'd5: begin
			dbgbuf[d_idx] <= v_data[15:0];
			r_sum  <= r_sum + v_data[15:0];
			d_idx  <= d_idx + 1'd1;
			v_addr <= v_addr + 25'd4;
			d_st   <= (d_idx == 8'd255) ? 3'd1 : (alt_on ? 3'd6 : 3'd0);
		end
		// ---- hand one block to the HPS
		3'd1: begin
			d_wr <= 1;
			if (sd_ack[1]) d_st <= 3'd2;
		end
		3'd2: begin
			if (!sd_ack[1]) begin
				d_wr  <= 0;
				d_lba <= d_lba + 1'd1;
				if (d_lba == (pass2 ? 32'd928 : 32'd728)) begin
					verifying <= 0;
					if (pass2) verified <= 1;
					else       pass2    <= 1;
				end else begin
					d_st <= (d_lba == (pass2 ? 32'd927 : 32'd727)) ? 3'd3 : (alt_on ? 3'd6 : 3'd0);
				end
			end
		end
		// ---- put the summary values in the last block
		3'd3: begin
			dbgbuf[0] <= w_sum[31:16];  dbgbuf[1] <= w_sum[15:0];
			dbgbuf[2] <= r_sum[31:16];  dbgbuf[3] <= r_sum[15:0];
			dbgbuf[4] <= n_word[31:16]; dbgbuf[5] <= n_word[15:0];
			dbgbuf[6] <= n_lost[31:16]; dbgbuf[7] <= n_lost[15:0];
			dbgbuf[8] <= rom_w0;        dbgbuf[9] <= rom_w1;
			dbgbuf[10] <= disk_crc[31:16]; dbgbuf[11] <= disk_crc[15:0];
			dbgbuf[12] <= dbg_crc[31:16];  dbgbuf[13] <= dbg_crc[15:0];
			dbgbuf[14] <= 16'hDEAD;     dbgbuf[15] <= 16'hBEEF;
			d_st <= 3'd1;
		end
		endcase
	end
`endif

`ifdef DJMAIN_DEBUG_LIGHT
	//------------------------------------------------ dumping work RAM
	// "Dump work RAM" in the OSD writes out the 64KB of work RAM as it stands.
	// The ROM's error handler leaves the stack pointer from the exception at
	// 0x40D000, which leads to both the exception type and where it died.
	// Each set is 128 blocks of work RAM, the summary in block 128, then one
	// block each for the four logs (129-132). The base blocks are 0, 200 and
	// 400.
	//
	// It also runs automatically at fixed times measured from boot, so the
	// contents can be inspected remotely without touching the OSD: once after
	// 5 seconds and once after 20.
	dump2_d <= status[48];
	// ---- the fetch ring: branch targets taken inside the interrupt handler
	run_d <= dbg_run;
	if (!run_d && dbg_run) begin icw <= 0; icp <= 0; ic_pend <= 0; ic_froz <= 0; end
	// Freeze on entry to the failure blink routine, which is only reached
	// when something has gone wrong.
	if (dbg_ce & ~ce_d & (dbg_addr >= 24'h00053E) & (dbg_addr <= 24'h00059C))
		ic_froz <= 1;
	// Restart from the top on each interrupt. Being a ring, what survives is
	// the tail of the path through the last interrupt handler that ran.
	if (dbg_trap & ~trap_d & ~b_run & ~ic_froz)
		begin icw <= 0; icp <= 0; ic_pend <= 0; in_isr <= 1; end
	else if (dbg_ic_v && dbg_ic_a == 24'h001BEC) in_isr <= 0;
	if (dbg_run && dbg_ic_v && !ic_pend && !b_run && !ic_froz && in_isr) last_ia <= dbg_ic_a;
	if (dbg_run && dbg_ic_v && !ic_pend && !b_run && !ic_froz && in_isr
	    && (dbg_ic_a != last_ia + 24'd2)) begin
		ica_l   <= dbg_ic_a;
		icd_l   <= dbg_ic_d;
		ic_pend <= 1;
		icp     <= 0;
	end else if (ic_pend) begin
		// One word per clock; writing several at once keeps it out of block RAM
		case (icp)
		2'd0: icbuf[icw] <= {8'd0, ica_l[23:16]};
		2'd1: icbuf[icw] <= ica_l[15:0];
		2'd2: icbuf[icw] <= icd_l;
		endcase
		icw <= (icw == 8'd251) ? 8'd0 : icw + 1'd1;   // a ring; 252 words per lap
		if (icp == 2'd2) ic_pend <= 0;
		icp <= icp + 1'd1;
	end

	mnt_d <= dbg_mounted;
`ifdef DJMAIN_DEBUG
	// ---- inside the boundary: what the i-cache received from SDRAM
	if ((!run_d && dbg_run) || (dbg_mounted && !mnt_d))
		begin inw <= 0; in_pend <= 0; otw <= 0; ot_pend <= 0; end
	if (dbg_run && dbg_iv && !in_pend && inw < 8'd252) begin
		in_a <= dbg_ia; in_d <= dbg_id; in_pend <= 1; inp <= 0;
	end else if (in_pend) begin
		case (inp)
		2'd0: inbuf[inw] <= {7'd0, in_a[24:16]};
		2'd1: inbuf[inw] <= in_a[15:0];
		2'd2: inbuf[inw] <= in_d[31:16];
		2'd3: inbuf[inw] <= in_d[15:0];
		endcase
		inw <= inw + 1'd1;
		if (inp == 2'd3) in_pend <= 0;
		inp <= inp + 1'd1;
	end

	// ---- outside the boundary: what the SDRAM controller actually returned
	// Deliberately ungated: if use_rom or verifying went high for an instant
	// and swapped the address out from under us, that should be caught too.
	if (dbg_run && sd_ack_m && !ot_pend && otw < 8'd252) begin
		ot_a <= sd_la; ot_d <= sd_dout_m; ot_pend <= 1; otp <= 0;
		ot_f <= {sd_lw, sd_ll, use_rom, verifying};
	end else if (ot_pend) begin
		case (otp)
		2'd0: otbuf[otw] <= {3'd0, ot_f, ot_a[24:16]};
		2'd1: otbuf[otw] <= ot_a[15:0];
		2'd2: otbuf[otw] <= ot_d[31:16];
		2'd3: otbuf[otw] <= ot_d[15:0];
		endcase
		otw <= otw + 1'd1;
		if (otp == 2'd3) ot_pend <= 0;
		otp <= otp + 1'd1;
	end
`endif

	// addr_out moves within an instruction, so counting it means nothing;
	// count cpu_ce, where the CPU actually steps. With the bus cycle off that
	// is the CPU speed setting's rate per second; with it on, fewer.
	ce_d <= dbg_ce;
	if (dbg_ce & ~ce_d) begin
		cpu_cnt <= cpu_cnt + 1'd1;
		addr_ce <= dbg_addr;      // the address at the step
	end
	if (dbg_err != 16'hFFFF) err_code <= dbg_err;

	// ---- CPU bus history from the interrupt onwards
	trap_d <= dbg_trap;
	if (!run_d && dbg_run) begin buw <= 0; bup <= 0; bu_pend <= 0; tcnt <= 0; end
	else if (dbg_trap & ~trap_d & ~b_run) begin tcnt <= 8'd40; buw <= 0; bup <= 0; end
	if (dbg_ce & ~ce_d & ~bu_pend & ~b_run & (tcnt != 8'd0)) begin
		bu_a <= dbg_addr; bu_d <= dbg_din; bu_pend <= 1; bup <= 0;
	end else if (bu_pend) begin
		case (bup)
		2'd0: bubuf[buw] <= {8'd0, bu_a[23:16]};
		2'd1: bubuf[buw] <= bu_a[15:0];
		2'd2: bubuf[buw] <= bu_d;
		endcase
		buw <= buw + 1'd1;
		if (bup == 2'd2) begin bu_pend <= 0; tcnt <= tcnt - 1'd1; end
		bup <= bup + 1'd1;
	end
	if (dbg_wr) wr_cnt <= wr_cnt + 1'd1;

	// Count while the core runs. Video and sound keep going even with the CPU
	// halted, so this uses the whole-core reset rather than nReset. With
	// nReset, halting the CPU would also stop the dump and the check.
`ifdef DJMAIN_DEBUG
	if (reset || !dbg_mounted) runt <= 0;
	else if (runt != 32'hFFFFFFFF) runt <= runt + 1'd1;
`endif

	// Start counting when the disk is mounted. Counting from power-on takes
	// the snapshot before the OSD work is done, capturing only the
	// pre-mount state.
	if (reset || (img_mounted[0] & ~img_m_d2)) begin
		tick <= 0;
		shot <= 0;
	end else if (dump_ready && tick != 32'hFFFFFFFF) begin
		tick <= tick + 1'd1;
	end
	img_m_d2 <= img_mounted[0];

	if (dump_ready && !b_run && !verifying && dbg_mounted &&
	    ((shot == 2'd0 && tick > 32'd480_000_000) ||    // 5 s
	     (shot == 2'd1 && tick > 32'd1_920_000_000)))   // 20 s
	begin
		b_run  <= 1;
		b_st   <= 3'd0;
		b_blk  <= 0;
		d_idx  <= 0;
		w_rd   <= 1;
		b_base <= (shot == 2'd0) ? 32'd0 : 32'd200;
		shot   <= shot + 1'd1;
	end
	else if ((status[48] != dump2_d) && !b_run && !verifying && dbg_mounted) begin
		b_run  <= 1;
		b_st   <= 3'd0;
		b_blk  <= 0;
		d_idx  <= 0;
		w_rd   <= 1;
		b_base <= 32'd400;
	end

	if (b_run) begin
		case (b_st)
		3'd0: begin w_addr <= {b_blk[6:0], d_idx}; b_st <= 3'd1; end
		3'd1: begin b_st <= 3'd2; end     // the read comes out a clock later
		3'd2: begin
			dbgbuf[d_idx] <= dbg_wram_q;
			d_idx <= d_idx + 1'd1;
			b_st  <= (&d_idx) ? 3'd3 : 3'd0;
		end
		3'd3: begin
			d_lba <= b_base + b_blk;
			d_wr  <= 1;
			if (sd_ack[1]) b_st <= 3'd4;
		end
		3'd4: begin
			if (!sd_ack[1]) begin
				d_wr <= 0;
				if (b_blk == 8'd128 || b_blk == 8'd129 || b_blk == 8'd130
				    || b_blk == 8'd131) begin
					// one block each: fetch ring, inside, outside, bus history
					b_blk <= b_blk + 1'd1;
					d_idx <= 0;
					b_st  <= 3'd6;
				end else if (b_blk == 8'd132) begin
					b_run <= 0;
					w_rd  <= 0;
				end else begin
					b_blk <= b_blk + 1'd1;
					b_st  <= (b_blk == 8'd127) ? 3'd5 : 3'd0;
				end
			end
		end
		// ---- copy a log into the buffer and write it out
		3'd6: begin
			// Blocks 130 and 131 are the boundary rings, which only full
			// debug has. The layout is kept either way so the block offsets
			// do not move; a light build writes zeros there.
			dbgbuf[d_idx] <= (b_blk == 8'd132) ? bubuf[d_idx]
			              : (b_blk == 8'd129) ? icbuf[d_idx]
`ifdef DJMAIN_DEBUG
			               : (b_blk == 8'd130) ? inbuf[d_idx]
			               :                     otbuf[d_idx];
`else
			               :                     16'd0;
`endif
			d_idx <= d_idx + 1'd1;
			if (&d_idx) b_st <= 3'd3;
		end
		// ---- the summary block
		3'd5: begin
			dbgbuf[0] <= dbg_err;
			dbgbuf[1] <= dbg_addr[23:8];
			dbgbuf[2] <= {dbg_addr[7:0], dbg_flags};
			dbgbuf[3] <= disk_crc[31:16];
			dbgbuf[4] <= disk_crc[15:0];
			dbgbuf[5] <= dbg_crc[31:16];
			dbgbuf[6] <= dbg_crc[15:0];
			dbgbuf[7] <= n_lost[15:0];
			dbgbuf[10] <= cpu_cnt[31:16];
			dbgbuf[11] <= cpu_cnt[15:0];
			dbgbuf[12] <= wr_cnt[31:16];
			dbgbuf[13] <= wr_cnt[15:0];
			dbgbuf[14] <= {13'd0, dbg_bst};
			dbgbuf[26] <= {8'd0, icw};   // next write position in the fetch ring
			dbgbuf[27] <= err_code;      // the failure code being blinked
			dbgbuf[25] <= {8'd0, buw};
			dbgbuf[28] <= {8'd0, tcnt};
			dbgbuf[58] <= dbg_vblcnt[31:16];  dbgbuf[59] <= dbg_vblcnt[15:0];
			dbgbuf[60] <= dbg_trapcnt[31:16]; dbgbuf[61] <= dbg_trapcnt[15:0];
			dbgbuf[62] <= dbg_vctl;
			dbgbuf[69] <= dbg_bgm[31:16];  // sprite lines missed
			dbgbuf[70] <= dbg_bgm[15:0];   // tile lines missed
			// IDE state: 63 is {last command, commands issued},
			// 64 is {interrupts, the STATUS last read}
			dbgbuf[63] <= dbg_ide[31:16];
			dbgbuf[64] <= dbg_ide[15:0];
			// what came back when vector 25 (the drive interrupt) was read
			dbgbuf[65] <= dbg_v64[31:16];
			dbgbuf[66] <= dbg_v64[15:0];
			// raw button state; a 0 bit is pressed
			dbgbuf[67] <= {inp1, inp0};
			dbgbuf[68] <= {8'd0, inp2};
			dbgbuf[29] <= dbg_v70h;   // what 0x70 returned (high word)
			dbgbuf[30] <= dbg_v70l;   // what 0x72 returned (low word)
			dbgbuf[31] <= dbg_n70;    // how often 0x70 was read
			dbgbuf[16] <= dbg_miss[31:16];
			dbgbuf[17] <= dbg_miss[15:0];
			dbgbuf[18] <= dbg_hit[31:16];
			dbgbuf[19] <= dbg_hit[15:0];
			dbgbuf[20] <= {8'd0, dbg_ic_a[23:16]};
			dbgbuf[21] <= dbg_ic_a[15:0];
			dbgbuf[22] <= dbg_ic_d;
			dbgbuf[23] <= {8'd0, addr_ce[23:16]};
			dbgbuf[24] <= addr_ce[15:0];
			dbgbuf[52] <= sd_ref_cnt[31:16]; dbgbuf[53] <= sd_ref_cnt[15:0];
			dbgbuf[54] <= n_word[31:16];  dbgbuf[55] <= n_word[15:0];
			dbgbuf[56] <= {7'd0, rom_addr[24:16]}; dbgbuf[57] <= rom_addr[15:0];
			// the title tune: vblanks from key-on to key-off-everything,
			// and VBlank interrupts accepted over the same span. MAME
			// gives 1121 for both.
			dbgbuf[32] <= dbg_bgmspan[31:16];
			dbgbuf[33] <= dbg_bgmspan[15:0];
			// the last channel to run into the end marker: how many such
			// key-offs happened, which channel, where, and what it read
			dbgbuf[34] <= {dbg_koff[55:48], 4'd0, dbg_koff[47:44]};
			dbgbuf[35] <= {8'd0, dbg_koff[39:32]};
			dbgbuf[36] <= dbg_koff[31:16];
			dbgbuf[37] <= dbg_koff[15:0];
			// CPU steps over the same span
			dbgbuf[38] <= dbg_bgmcpu[31:16];
			dbgbuf[39] <= dbg_bgmcpu[15:0];
			// How much of a frame the CPU spends working, and the four
			// parts of the title tune. See dbg_work in djmain_main.vhd.
			dbgbuf[40] <= dbg_work[31:16];   // worst case work steps
			dbgbuf[41] <= dbg_work[15:0];    // the most recent one
			dbgbuf[42] <= dbg_sect1[31:16];  // times at 0x1BC14
			dbgbuf[43] <= dbg_sect1[15:0];   // times at 0x1BD34
			dbgbuf[44] <= dbg_sect2[31:16];  // times at 0x1BD90
			dbgbuf[45] <= dbg_sect2[15:0];   // times at 0x1BD02
			dbgbuf[46] <= dbg_sect3[31:16];  // first vblank at 0x1BC14
			dbgbuf[47] <= dbg_sect3[15:0];   // first vblank at 0x1BD90
			// The key-on / key-off log is read out a word at a time in the
			// state below, since it is 16 entries of 32 bits.
			k_idx <= 5'd0;
			dbgbuf[138] <= dbg_promo[31:16];
			dbgbuf[139] <= dbg_promo[15:0];
			// Worst and last vblank-to-input-read, in CPU ticks
			dbgbuf[140] <= dbg_lat[31:16];
			dbgbuf[141] <= dbg_lat[15:0];
			// How far channel 0 had played at three points of the tune.
			dbgbuf[48] <= {8'd0, dbg_pos47[23:16]};   dbgbuf[49] <= dbg_pos47[15:0];
			dbgbuf[50] <= {8'd0, dbg_pos547[23:16]};  dbgbuf[51] <= dbg_pos547[15:0];
			dbgbuf[104] <= {8'd0, dbg_pos1121[23:16]}; dbgbuf[105] <= dbg_pos1121[15:0];
			// Where the three loops of the tune start, in frames from its
			// own start.
			dbgbuf[122] <= dbg_split[47:32];
			dbgbuf[123] <= dbg_split[31:16];
			dbgbuf[124] <= dbg_split[15:0];
			dbgbuf[8] <= 16'hCAFE;
			dbgbuf[9] <= 16'hBABE;
			b_st <= 3'd7;
		end
		// ---- copy the key-on log in, then write the block out
		3'd7: begin
			// One entry per beat: the port takes a clock to answer.
			if (k_idx != 0) begin
				dbgbuf[72 + ((k_idx - 1) << 1)]     <= dbg_kon_q[31:16];
				dbgbuf[72 + ((k_idx - 1) << 1) + 1] <= dbg_kon_q[15:0];
			end
			// The four terminator events ride along on the same walk.
			if (k_idx != 0 && k_idx <= 4) begin
				dbgbuf[106 + ((k_idx - 1) << 2)]     <= dbg_kev_q[63:48];
				dbgbuf[106 + ((k_idx - 1) << 2) + 1] <= dbg_kev_q[47:32];
				dbgbuf[106 + ((k_idx - 1) << 2) + 2] <= dbg_kev_q[31:16];
				dbgbuf[106 + ((k_idx - 1) << 2) + 3] <= dbg_kev_q[15:0];
			end
			// The arbiter's six counters ride along too.
			if (k_idx != 0 && k_idx <= 6) begin
				dbgbuf[126 + ((k_idx - 1) << 1)]     <= dbg_arb_q[31:16];
				dbgbuf[126 + ((k_idx - 1) << 1) + 1] <= dbg_arb_q[15:0];
			end
			if (k_idx == 16) b_st <= 3'd3;
			else k_idx <= k_idx + 5'd1;
		end
		endcase
	end

`endif

	// Index 0 always comes first in an MRA, so starting it clears what a
	// previous title left: a title without index 4 skips nothing, and one
	// without index 2 runs as a plain beatmania title.
	if (ioctl_download && !ioctl_dl_d && ioctl_index == 0) begin
		disk_crc  <= 0;
		post_skip <= 0;
		game_type <= 0;
	end
	else begin
		if (ioctl_wr && ioctl_index == 1)
			disk_crc <= {disk_crc[15:0], ioctl_dout[7:0], ioctl_dout[15:8]};
		if (ioctl_wr && ioctl_index == 4)
			post_skip <= {post_skip[15:0], ioctl_dout[7:0], ioctl_dout[15:8]};
		// Which kind of game this is, handed over by the MRA as one byte of
		// flags. See the popn / map_swap wires below for what each bit does.
		if (ioctl_wr && ioctl_index == 2)
			game_type <= ioctl_dout[7:0];
	end

	// The ATA password. Cleared when a new ROM load or password load starts,
	// so a previous title's password is never kept.
	ioctl_dl_d <= ioctl_download;
	if (ioctl_download && !ioctl_dl_d && (ioctl_index == 0|| ioctl_index == 3)) begin
		key_n    <= 0;
		key_over <= 0;
		ata_key  <= 0;
	end
	else if (ioctl_wr && ioctl_index == 3) begin
		if (ioctl_addr[26:5] == 0) begin
			ata_key[255 - {ioctl_addr[4:1], 4'd0} -: 16] <= {ioctl_dout[7:0], ioctl_dout[15:8]};
			key_n <= key_n + 5'd1;
		end
		else key_over <= 1;
	end
end

//============================================================================
// SDRAM
//
// The controller is rtl/sdram.vhd. It has two users here:
//   - the ROM transfer (at startup only)
//   - the core (through the arbiter inside djmain_main)
// The core is held in reset during the transfer, so picking one or the other
// is all that is needed.
//
// A user's request is still asserted on the clock after its ack, so care is
// needed not to accept it twice. The
// controller stops accepting for one clock to handle it.
//============================================================================
wire [24:0] sd_addr_c;
wire        sd_req_c, sd_we_c, sd_long_c;
wire  [1:0] sd_be_c;
wire [15:0] sd_din_c;
wire [31:0] sd_dout_c;
wire        sd_ack_c;

wire        sdram_ready;
wire        sd_ack_m;
// The request the controller actually accepted, to spot a mismatch between
// the address asked for and the address read
wire [24:0] sd_la;
wire        sd_lw, sd_ll;
wire [63:0] sd_dq_hist;   // raw DQ values around the capture
wire        sd_oe_seen;   // did we drive the bus during that transaction
wire [31:0] sd_ref_cnt;   // refreshes issued

// During the ROM transfer and the read-back, connect those; otherwise the core
wire        use_rom  = rom_download | !fifo_empty | rom_req;
wire [24:0] v_addr_m  = v_alt ? (v_addr | 25'h800000) : v_addr;
wire [24:0] sd_addr_m = use_rom ? rom_addr : verifying ? v_addr_m : sd_addr_c;
wire        sd_req_m  = use_rom ? rom_req  : verifying ? v_req    : sd_req_c;
wire        sd_we_m   = use_rom ? 1'b1     : verifying ? 1'b0     : sd_we_c;
wire        sd_long_m = use_rom ? 1'b0     : verifying ? 1'b1     : sd_long_c;
wire  [1:0] sd_be_m   = use_rom ? 2'b11    : verifying ? 2'b11    : sd_be_c;
wire [15:0] sd_din_m  = use_rom ? rom_data : verifying ? 16'd0    : sd_din_c;

wire [31:0] sd_dout_m;
assign sd_dout_c = sd_dout_m;
assign sd_ack_c  = (use_rom | verifying) ? 1'b0 : sd_ack_m;

sdram sdram
(
	.clk(clk_96),
	.init(~pll_locked),
`ifdef DJMAIN_DEBUG
	.cl3(status[43]),
`else
	.cl3(1'b0),      // CAS 2
`endif


	.m_addr(sd_addr_m),
	.m_req(sd_req_m),
	.m_we(sd_we_m),
	.m_long(sd_long_m),
	.m_be(sd_be_m),
	.m_din(sd_din_m),
	.m_dout(sd_dout_m),
	.m_ack(sd_ack_m),
	.ready(sdram_ready),
	.dbg_la(sd_la), .dbg_lw(sd_lw), .dbg_ll(sd_ll),
	.dbg_dq(sd_dq_hist), .dbg_oe(sd_oe_seen), .dbg_ref(sd_ref_cnt),

	.SDRAM_DQ(SDRAM_DQ),
	.SDRAM_A(SDRAM_A),
	.SDRAM_DQML(SDRAM_DQML),
	.SDRAM_DQMH(SDRAM_DQMH),
	.SDRAM_BA(SDRAM_BA),
	.SDRAM_nCS(SDRAM_nCS),
	.SDRAM_nWE(SDRAM_nWE),
	.SDRAM_nRAS(SDRAM_nRAS),
	.SDRAM_nCAS(SDRAM_nCAS),
	.SDRAM_CKE(SDRAM_CKE)
);

// The clock to the SDRAM is shifted half a period, generated as a DDR output
altddio_out #(
	.extend_oe_disable("OFF"),
	.intended_device_family("Cyclone V"),
	.invert_output("OFF"),
	.lpm_hint("UNUSED"),
	.lpm_type("altddio_out"),
	.oe_reg("UNREGISTERED"),
	.power_up_high("OFF"),
	.width(1)
) sdramclk_ddr (
	// At 0 degrees the SDRAM clocks on the same edge we do. Comparing against
	// 180 shows which way the read timing margin leans.
`ifdef DJMAIN_DEBUG
	.datain_h(status[47] ? 1'b1 : 1'b0),
	.datain_l(status[47] ? 1'b0 : 1'b1),
`else
	.datain_h(1'b0),   // 180 degrees
	.datain_l(1'b1),
`endif
	.outclock(clk_96),
	.dataout(SDRAM_CLK),
	.aclr(1'b0),
	.aset(1'b0),
	.oe(1'b1),
	.outclocken(1'b1),
	.sclr(1'b0),
	.sset(1'b0)
);

//============================================================================
// Getting through the power-on self test faster
//
// Measured: 4th MIX takes 4,012 frames (66 seconds) to boot, and 75% of that
// is the memory test at 0x0031A8 -- a real test that writes a byte pattern
// across RAM and reads all of it back. It only returns pass/fail in a
// register and initialises nothing, so finishing it early breaks nothing.
//
// Patching the ROM to skip it is not an option: the ROM checksums itself, so
// changing one byte stops the boot with PRG ROM ERROR.
//
// So only the CPU's rate changes. The ROM is untouched, the checksum passes,
// the test really runs, and it finishes sooner. The rate returns to normal at
// the first disk read.
//
// 16MHz with a four-tick bus cycle -> 24MHz with none. Do not go faster: the
// timing constraints assume the CPU only advances once every 4 clocks.
//============================================================================
wire fast_boot_opt = status[40];

// Index 5 is the MRA's judgement window table; see rtl/judge_table.vhd. A new
// ROM load or table load starts from an empty table.
wire judge_clear = ioctl_download && !ioctl_dl_d && (ioctl_index == 8'd0 || ioctl_index == 8'd5);
wire judge_we    = ioctl_wr && (ioctl_index == 8'd5);

// The OSD lists the bus cycle as 4clk (the default, value 0), 3clk, 5clk,
// 6clk, Off. djmain_main takes 2 + n ticks per memory step, 0 for none.
reg [2:0] bus_cyc;
always @(*) begin
	case (status[71:69])
		3'd1: bus_cyc = 3'd1;
		3'd2: bus_cyc = 3'd3;
		3'd3: bus_cyc = 3'd4;
		3'd4: bus_cyc = 3'd0;
		default: bus_cyc = 3'd2;
	endcase
end

// The end is detected by the CPU reading the IDE data register (ide_read).
// sd_buff_wr is no good as a marker, because it also fires during the
// ROM/disk check right after mounting.
wire ide_read;
reg  fast_boot = 0;

always @(posedge clk_96) begin
	if (reset) fast_boot <= fast_boot_opt;
	else       fast_boot <= fast_boot_opt & ~ide_read;
end

//============================================================================
// Inputs
//
// The mapping was measured from MAME 0.289's ioport definitions.
// Everything is active low: an unpressed bit reads 1.
//
//   inp0 (BTN1)  bits 0..4 = 1P keys 5..1, bit 5 = unknown,
//                bit 6 = 2P key 1, bit 7 = 2P key 2
//   inp1 (BTN2)  bits 0..2 = 2P keys 3..5, bit 3 = unknown,
//                bit 4 = 1P start, bit 5 = 2P start, bit 6 = effect,
//                bit 7 = coin
//   inp2 (BTN3)  bit 0 = test, bit 1 = reset, bit 2 = service
//                Effect doubles as the confirm button in the system test
//                menu, so it goes on the joystick alongside test.
//   inp3..5      DIP switches 1..3
//
// MiSTer joystick buttons start at bit 4. Matching the CONF_STR line
// "J1,Key 1..Key 5,Start,Coin,Test,Effect":
//   bits 4..8 = keys 1..5, bit 9 = start, bit 10 = coin,
//   bit 11 = test, bit 12 = effect
// The service coin does not fit within the mapping limit, so it is only on
// keyboard 9.
//============================================================================
// Pop'n Music, measured from the same driver's POPN_INPUT:
//   inp0  bit0..4 = buttons 5..1, bit5 = unknown, bit6 = button 6,
//         bit7 = button 7
//   inp1  bit0 = button 8, bit1 = button 9, bit7 = coin
//   inp2  the same test / reset / service as beatmania
// There is no start button and no turntable. Buttons 1 to 5 sit on the same
// joystick bits as the beatmania keys, and 6 to 9 on the four added after
// Effect.
//
// The byte the MRA hands over at ROM index 2 says which kind of game this
// is, one bit at a time: bit 0 wires the buttons up the Pop'n Music way,
// bit 1 exchanges the IDE and tile VRAM quarters, which only Pop'n Music 1
// needs, bit 2 says the disk is locked with an ATA password (4th MIX and
// later; see rtl/ide.vhd). So 00 = beatmania without a password, 04 =
// beatmania with one, 01 = Pop'n Music 2 and 3, 03 = Pop'n Music 1.
wire popn     = game_type[0];
wire map_swap = game_type[1];
wire sec_req  = game_type[2];

wire [7:0] bm_inp0 = ~{joy1[5], joy1[4], 1'b0,
                       joy0[4], joy0[5], joy0[6], joy0[7], joy0[8]};
wire [7:0] bm_inp1 = ~{joy0[10], joy0[12] | key_effect,
                       joy1[9] | key_start2, joy0[9] | key_start1,
                       1'b0, joy1[8], joy1[7], joy1[6]};

wire [7:0] pn_inp0 = ~{joy0[14], joy0[13], 1'b0,
                       joy0[4], joy0[5], joy0[6], joy0[7], joy0[8]};
wire [7:0] pn_inp1 = ~{joy0[10], 5'b00000, joy0[16], joy0[15]};

wire [7:0] inp0 = popn ? pn_inp0 : bm_inp0;
wire [7:0] inp1 = popn ? pn_inp1 : bm_inp1;
wire [7:0] inp2 = ~{5'b00000, key_service, 1'b0, joy0[11]};
wire [7:0] inp3 = sw[0];
wire [7:0] inp4 = sw[1];
wire [7:0] inp5 = sw[2];

//============================================================================
// Turntable
//
// The core wants the raw 8-bit encoder count: it moves up and down as the
// table turns and wraps from 255 to 0. The accumulation and the multiply by
// 70 happen inside the core (rtl/turntable.vhd).
//
// The count is the sum of four inputs:
//   1. a spinner (MiSTer puts the delta in bits 7:0 and toggles bit 8)
//   2. horizontal mouse movement
//   3. an analog stick held over (it keeps turning while held), on both the X
//      and Y axes. A PlayStation controller through a USB adapter reports the
//      turntable on the Y axis (measured: 0 clockwise, 255 anticlockwise, 127
//      at rest; the value carries direction only, not speed).
//   4. the d-pad, all four directions, turning at a fixed rate. MAME models
//      this as a horizontal dial (IPT_DIAL) and only uses left/right, but
//      MiSTer insists on mapping all four directions, so up and down are
//      given the same effect rather than wasted. Up matches right, down
//      matches left.
//
// The rate for 3 and 4 is selected in the OSD (Turntable speed): it sets the
// interval between counts.
//============================================================================
// One step of the dial every `period` clocks of the 96MHz clock.
//
// An OSD option always starts on its first entry, so the default has to come
// first. The MRA's <switches default> cannot be used instead: MiSTer only
// reads three switch bytes, the ones the real board has.
wire [3:0] tt_speed = status[55:52];
reg  [21:0] tt_period;
always @(*) begin
	// How many song list entries a steady turn moves per second. The list
	// moves one entry per eight units, a unit is 256/70 notches, so the
	// period for n entries a second is 96e6*70/(2048*n) clocks.
	case (tt_speed)
		4'd1:    tt_period = 22'd1640625;   //  2/s  17.1ms
		4'd2:    tt_period = 22'd1093750;   //  3/s  11.4ms
		4'd3:    tt_period = 22'd546875;    //  6/s   5.7ms
		4'd4:    tt_period = 22'd410156;    //  8/s   4.3ms
		4'd5:    tt_period = 22'd273437;    // 12/s   2.8ms
		default: tt_period = 22'd820312;    //  4/s   8.5ms
	endcase
end

// Acceleration. The real board has none: turntable_r in MAME's driver is
// delta * 70 with the top byte returned, and nothing there depends on how
// fast the record is turning. This is a comfort feature for playing on a pad,
// where holding a direction is the only way to move the song list, and it is
// off by default so the measured behaviour stays the default. Held for a
// sixth of a second the steps come twice as fast, held for a third of a
// second four times.
wire tt_accel = status[57];

// From 3rd MIX on, turning the turntable one way moves the list the other way
// compared with 1st and 2nd MIX. MAME 0.289 reads the dial the same for every
// title (no PORT_REVERSE anywhere in the driver, confirmed against
// `mame -listxml` for all twelve sets), so this is the game's own doing, not
// something the board does. Negating the count negates the delta the driver
// computes, which is all that is needed.
wire tt_inv = status[58];
wire hold0 = joy0[0] || joy0[1] || joy0[2] || joy0[3]
          || $signed(joy0_ana[7:0])  >  8'sd32 || $signed(joy0_ana[7:0])  < -8'sd32
          || $signed(joy0_ana[15:8]) >  8'sd32 || $signed(joy0_ana[15:8]) < -8'sd32;
wire hold1 = joy1[0] || joy1[1] || joy1[2] || joy1[3]
          || $signed(joy1_ana[7:0])  >  8'sd32 || $signed(joy1_ana[7:0])  < -8'sd32
          || $signed(joy1_ana[15:8]) >  8'sd32 || $signed(joy1_ana[15:8]) < -8'sd32;
reg [25:0] hold_c0 = 0, hold_c1 = 0;
// Thresholds are single bits of the counter rather than compares against a
// decimal number: a 26-bit comparator here does not make 96MHz. At 96MHz bit
// 24 is 0.17s and bit 25 is 0.35s, which is close enough for a feel setting.
wire [1:0] boost0 = !tt_accel ? 2'd0 : hold_c0[25] ? 2'd2 : hold_c0[24] ? 2'd1 : 2'd0;
wire [1:0] boost1 = !tt_accel ? 2'd0 : hold_c1[25] ? 2'd2 : hold_c1[24] ? 2'd1 : 2'd0;
// Each player counts down its own period and steps the dial at zero. The
// reload value is registered: it only changes with the OSD setting or when
// the boost steps, neither of which needs to land on an exact clock.
reg [21:0] tt_rel0 = 22'd820312, tt_rel1 = 22'd820312;
always @(posedge clk_96) begin
	tt_rel0 <= tt_period >> boost0;
	tt_rel1 <= tt_period >> boost1;
end

reg  [7:0] dial0 = 0, dial1 = 0;
// The first step of a turn is worth a whole unit of what the game reads, the
// rest one encoder notch each.
//
// What the CPU reads is the high byte of an accumulator that gains notch*70 on
// every read, and the game moves the song list one entry per eight of those.
// Measured on hardware: a turn of 94
// notches moved the value 26 and the list three entries, and a turn back of 89
// notches moved it 24 and the list three the other way. A single notch is
// therefore 0.27 of a unit and a small turn can do nothing at all.
//
// Every notch reaches the accumulator whatever the read timing, so the
// accumulator is exactly 70*dial and its low byte is (70*dial)&0xff, which is
// known here. Sending ceil((2048-low)/70) notches -- 26 to 30 -- moves the
// value by exactly eight. Turning the other way needs ceil((1793+low)/70).
//
// It is worth a knob because the two places a turntable is used want opposite
// things: picking a song wants one flick to be one entry, playing wants the
// turn itself. `Turntable first step` switches it off.
wire tt_kick = ~status[64];
reg  first0 = 1, first1 = 1;
// Registered: taking the OSD bit (Turntable invert) straight into the
// turntable's arithmetic puts a combinational path from the HPS clock domain
// into the adder, which does not make 96MHz.
reg [7:0] dial0_o = 0, dial1_o = 0;
always @(posedge clk_96) begin
	dial0_o <= tt_inv ? -dial0 : dial0;
	dial1_o <= tt_inv ? -dial1 : dial1;
end
reg [25:0] dial_cnt0 = 0, dial_cnt1 = 0;
// One clock per step, taken from the counter's top bit and registered before
// use to make timing at 96MHz.
reg        dial_tick0 = 0, dial_tick1 = 0;
// Taken from the count the CPU is given, not the raw one: with Turntable
// invert on the two are negatives of each other, and the accumulator follows
// the one the CPU is given.
wire [7:0] lo0 = dial0_o * 8'd70;
wire [7:0] lo1 = dial1_o * 8'd70;
reg  [4:0] up0 = 30, up1 = 30, dn0 = 26, dn1 = 26;
always @(posedge clk_96) begin
	up0 <= (lo0 >= 8'd228) ? 5'd26 : (lo0 >= 8'd158) ? 5'd27 : (lo0 >= 8'd88) ? 5'd28 : (lo0 >= 8'd18) ? 5'd29 : 5'd30;
	up1 <= (lo1 >= 8'd228) ? 5'd26 : (lo1 >= 8'd158) ? 5'd27 : (lo1 >= 8'd88) ? 5'd28 : (lo1 >= 8'd18) ? 5'd29 : 5'd30;
	dn0 <= (lo0 >= 8'd238) ? 5'd30 : (lo0 >= 8'd168) ? 5'd29 : (lo0 >= 8'd98) ? 5'd28 : (lo0 >= 8'd28) ? 5'd27 : 5'd26;
	dn1 <= (lo1 >= 8'd238) ? 5'd30 : (lo1 >= 8'd168) ? 5'd29 : (lo1 >= 8'd98) ? 5'd28 : (lo1 >= 8'd28) ? 5'd27 : 5'd26;
end
// With invert on, adding to the raw count takes the accumulator down, so the
// two tables swap over.
wire [7:0] stepu0 = (first0 && tt_kick) ? {3'd0, (tt_inv ? dn0 : up0)} : 8'd1;
wire [7:0] stepu1 = (first1 && tt_kick) ? {3'd0, (tt_inv ? dn1 : up1)} : 8'd1;
wire [7:0] stepd0 = (first0 && tt_kick) ? {3'd0, (tt_inv ? up0 : dn0)} : 8'd1;
wire [7:0] stepd1 = (first1 && tt_kick) ? {3'd0, (tt_inv ? up1 : dn1)} : 8'd1;
reg        ps2_tog = 0, sp0_tog = 0, sp1_tog = 0;

wire signed [8:0] mouse_dx = {ps2_mouse[4], ps2_mouse[15:8]};

// Written with explicit priority so each signal is assigned in one place.
always @(posedge clk_96) begin
	ps2_tog  <= ps2_mouse[24];
	sp0_tog  <= spin0[8];
	sp1_tog  <= spin1[8];
	// Reload when the count has gone below zero, which the top bit says on
	// its own. A 22-bit test for zero feeding the reload does not make 96MHz.
	// Gated on hold: the parked value has bit 25 set, so without this the tick
	// stays high the whole time nothing is being turned and the cycle after a
	// turn starts gets a second step it should not have.
	dial_tick0 <= dial_cnt0[25] & hold0;
	dial_tick1 <= dial_cnt1[25] & hold1;
	if (!hold0) first0 <= 1; else if (dial_tick0) first0 <= 0;
	if (!hold1) first1 <= 1; else if (dial_tick1) first1 <= 0;
	// While nothing is being turned the counter is parked expired, so the first
	// step lands on the clock after the turn starts instead of waiting out
	// whatever was left of the period -- up to 8.5ms at the default 4/s. The PS
	// turntable through the USB adapter reports direction only, never speed, so
	// it comes in on this path and the wait would show as lag.
	dial_cnt0  <= !hold0 ? 26'h2000000 : dial_cnt0[25] ? {4'd0, tt_rel0} : dial_cnt0 - 1'd1;
	dial_cnt1  <= !hold1 ? 26'h2000000 : dial_cnt1[25] ? {4'd0, tt_rel1} : dial_cnt1 - 1'd1;
	hold_c0 <= hold0 ? (&hold_c0 ? hold_c0 : hold_c0 + 1'd1) : 26'd0;
	hold_c1 <= hold1 ? (&hold_c1 ? hold_c1 : hold_c1 + 1'd1) : 26'd0;

	// Which way a turn moves the encoder count, measured on hardware on the
	// song select screen:
	//   clockwise     -> count up   -> the record on screen turns clockwise
	//   anticlockwise -> count down -> it turns anticlockwise
	// So a turn and the record agree, which is what the real cabinet does.
	// 1P
	if (spin0[8] != sp0_tog)
		dial0 <= dial0 + spin0[7:0];
	else if (ps2_mouse[24] != ps2_tog)
		dial0 <= dial0 + mouse_dx[7:0];
	else if (dial_tick0) begin
		if (joy0[0] || joy0[3] ||
		    $signed(joy0_ana[7:0])  >  8'sd32 ||
		    $signed(joy0_ana[15:8]) < -8'sd32) dial0 <= dial0 + stepu0;
		else if (joy0[1] || joy0[2] ||
		    $signed(joy0_ana[7:0])  < -8'sd32 ||
		    $signed(joy0_ana[15:8]) >  8'sd32) dial0 <= dial0 - stepd0;
	end

	// 2P
	if (spin1[8] != sp1_tog)
		dial1 <= dial1 + spin1[7:0];
	else if (dial_tick1) begin
		if (joy1[0] || joy1[3] ||
		    $signed(joy1_ana[7:0])  >  8'sd32 ||
		    $signed(joy1_ana[15:8]) < -8'sd32) dial1 <= dial1 + stepu1;
		else if (joy1[1] || joy1[2] ||
		    $signed(joy1_ana[7:0])  < -8'sd32 ||
		    $signed(joy1_ana[15:8]) >  8'sd32) dial1 <= dial1 - stepd1;
	end
end

//============================================================================
// the core
//============================================================================
wire        ce_pix;
wire  [7:0] r, g, b;
wire        hs, vs, hblank, vblank;
wire [15:0] aud_l, aud_r;
wire        disk_bad;
wire [31:0] dbg_crc;
wire [23:0] dbg_addr;
wire  [7:0] dbg_flags;
wire [15:0] dbg_err;
wire [15:0] dbg_v70h, dbg_v70l, dbg_n70, dbg_din;
wire        dbg_trap;
wire [31:0] dbg_vblcnt, dbg_trapcnt;
wire [15:0] dbg_vctl;
wire [31:0] dbg_ide;
wire [31:0] dbg_v64;
wire [31:0] dbg_lat;   // vblank IRQ to input read, CPU ticks (max, last)
wire [31:0] dbg_tt;    // turntable: value to the CPU / reads per frame
wire [31:0] dbg_bgm;   // lines missed (high = sprites, low = tiles)
wire [15:0] dbg_wram_q;
wire        dbg_wr;
wire  [2:0] dbg_bst;
wire        dbg_ce;
wire [31:0] dbg_hit, dbg_miss;
wire [23:0] dbg_ic_a;
wire [15:0] dbg_ic_d;
wire        dbg_ic_v, dbg_run;
wire [31:0] dbg_bgmspan;
wire [55:0] dbg_koff;
wire [31:0] dbg_bgmcpu;
wire [31:0] dbg_work;
wire [31:0] dbg_sect1, dbg_sect2, dbg_sect3;
wire [31:0] dbg_kon_q;
wire [23:0] dbg_pos47, dbg_pos547, dbg_pos1121;
wire [63:0] dbg_kev_q;
wire [47:0] dbg_split;
wire [31:0] dbg_arb_q, dbg_promo;
// Picked combinationally so the answer is on the same beat the walk
// stores it; a registered index would be one port behind.
wire [2:0]  arb_idx = (k_idx >= 5'd1 && k_idx <= 5'd6) ? (k_idx[2:0] - 3'd1) : 3'd0;
wire [24:0] dbg_ia;
wire [31:0] dbg_id;
wire        dbg_iv;

djmain_main djmain
(
	.clk   (clk_96),
	.reset (reset),

	.inp0(inp0), .inp1(inp1), .inp2(inp2),
	.inp3(inp3), .inp4(inp4), .inp5(inp5),
	.tt0(dial0_o), .tt1(dial1_o),

	.sd_addr(sd_addr_c), .sd_req(sd_req_c), .sd_we(sd_we_c),
	.sd_long(sd_long_c), .sd_be(sd_be_c), .sd_din(sd_din_c),
	.sd_dout(sd_dout_c), .sd_ack(sd_ack_c),

	.hd_lba(sd_lba[0]), .hd_rd(sd_rd[0]), .hd_ack(sd_ack[0]),
	.hd_buff_dout(sd_buff_dout), .hd_buff_wr(sd_buff_wr),
	.img_mounted(img_mounted[0]), .img_size(img_size),

	.fast_boot(fast_boot), .post_skip(post_skip[23:0]), .ide_read(ide_read),
	.judge_mode(status[73:72]), .judge_extra(status[75:74]), .judge_clear(judge_clear), .judge_we(judge_we),
	.judge_data({ioctl_dout[7:0], ioctl_dout[15:8]}),
	.disk_crc_exp(disk_crc), .disk_bad(disk_bad), .map_swap(map_swap),
	.sec_req(sec_req), .key_valid(key_valid), .ata_key(ata_key),
	.dbg_crc(dbg_crc), .dbg_addr(dbg_addr), .dbg_flags(dbg_flags),
	.dbg_err(dbg_err),
	.dbg_v70h(dbg_v70h), .dbg_v70l(dbg_v70l), .dbg_n70(dbg_n70),
	.dbg_din(dbg_din), .dbg_trap(dbg_trap),
	.dbg_vblcnt(dbg_vblcnt), .dbg_trapcnt(dbg_trapcnt), .dbg_vctl(dbg_vctl),
	.dbg_ide(dbg_ide), .dbg_v64(dbg_v64), .dbg_bgm(dbg_bgm), .dbg_tt(dbg_tt), .dbg_lat(dbg_lat),
	.dbg_wram_a(w_addr), .dbg_wram_rd(w_rd), .dbg_wram_q(dbg_wram_q),
	.dbg_wr(dbg_wr), .dbg_bst(dbg_bst), .dbg_ce(dbg_ce),
	.dbg_hit(dbg_hit), .dbg_miss(dbg_miss),
	.dbg_ic_a(dbg_ic_a), .dbg_ic_d(dbg_ic_d),
	.dbg_ic_v(dbg_ic_v), .dbg_run(dbg_run),
	.dbg_bgmspan(dbg_bgmspan),
	.dbg_koff(dbg_koff),
	.dbg_bgmcpu(dbg_bgmcpu),
	.dbg_work(dbg_work),
	.dbg_sect1(dbg_sect1), .dbg_sect2(dbg_sect2), .dbg_sect3(dbg_sect3),
	.dbg_kon_a(k_idx), .dbg_kon_q(dbg_kon_q),
	.dbg_pos47(dbg_pos47), .dbg_pos547(dbg_pos547), .dbg_pos1121(dbg_pos1121),
	.dbg_kev_a(k_idx[1:0]), .dbg_kev_q(dbg_kev_q),
	.dbg_split(dbg_split),
	.cpu_rate(status[61:60]), .bus_cyc(bus_cyc),
	.dbg_arb_a(arb_idx), .dbg_arb_q(dbg_arb_q), .dbg_promo(dbg_promo),
`ifdef DJMAIN_DEBUG
	.no_icache(status[42]),
	.solo_cpu(status[46]),
	.halt_cpu(status[59]),
`else
	.no_icache(1'b0),
	.solo_cpu(1'b0),
	.halt_cpu(1'b0),
`endif
	// Halt the CPU while the dump has borrowed the work RAM read port
	.pause_cpu(w_rd),
	// Hold the game still while the OSD is open. The CPU stops where it is and
	// no more audio samples are made; video keeps running, so the last frame
	// stays on screen behind the menu.
	.pause(OSD_STATUS),
`ifdef DJMAIN_DEBUG
	.cpu_slow(status[45:44]),
`else
	.cpu_slow(2'b00),
`endif

	.dbg_ia(dbg_ia), .dbg_id(dbg_id), .dbg_iv(dbg_iv),

	.ce_pix(ce_pix),
	.vid_r(r), .vid_g(g), .vid_b(b),
	.hs(hs), .vs(vs), .hblank(hblank), .vblank(vblank),

	.aud_l(aud_l), .aud_r(aud_r)
);

assign AUDIO_L = aud_l;
assign AUDIO_R = aud_r;

//============================================================================
// video
//============================================================================
// arcade_video drives CLK_VIDEO / CE_PIXEL / VGA_SL; assigning them here
// would drive them twice
wire [2:0] fx = status[51:49];

// Show solid red when the ROM and disk versions do not match. The core holds
// the CPU, so the screen would otherwise stay black with no hint why.
wire [23:0] rgb_base = disk_bad ? 24'hFF0000 : {r, g, b};

//----------------------------------------------------------------------------
// Debug overlay
//
// There is no way to look inside the running hardware, so the important values
// are drawn in the top left of the screen. To avoid needing a font, each bit
// is one square, most significant on the left.
//
//   row 0  IDE state
//   row 1  the address the CPU is on
//   row 2  the button inputs as the core sees them (inp2 / inp1 / inp0)
//   row 3  CPU clock enables
//   row 4  work RAM writes
//   row 5  raw 2P / 1P joystick bits
//   row 6  lines missed (sprites / tiles)
//   row 7  turntable
//
// The rows are described in more detail at dbg_line below. dbg_flags (in the
// dump), from the top: 000 / read the IDE / disk mounted / check failed /
// check finished / VBlank pending.
//----------------------------------------------------------------------------
reg  [9:0] hcnt = 0, vcnt = 0;
reg        hb_d = 0;

`ifdef DJMAIN_DEBUG
localparam DBG_X = 10'd8;    // top-left position
localparam DBG_Y = 10'd8;
// Each square is 8x8 pixels; a power of two turns the division into a bit slice
wire [9:0] dx = hcnt - DBG_X;
wire [9:0] dy = vcnt - DBG_Y;

// Values from the CPU are registered first. Feeding them raw into the pixel
// decision reaches from the register file through a 32-to-1 select and does
// not make timing at 96MHz.
// The last instruction fetch: the low 16 bits of the address and the 16 bits
// that came back. No row shows it; it is kept ready to be put on a row. Read
// next to row 0 (the IDE state) and row 1 (the address the CPU is on), it
// says where the CPU stopped if the game hangs around a disk read.
reg [31:0] dbg_ic_r = 0;
always @(posedge clk_96) begin
	dbg_ic_r <= {dbg_ic_a[15:0], dbg_ic_d};
end

// row 0 ... IDE state (last command / commands issued / interrupts / STATUS)
// row 1 ... the address the CPU is on; if the POST keeps restarting it drops
//           back to low addresses periodically
//
// row 5 ... raw 1P / 2P input. The right 16 squares are 1P, the left 16 are
//           2P, and a pressed button fills in (this one is active high). It
//           shows whether input reaches the core at all, before the core's own
//           interpretation of it.
//
// row 7 ... turntable. From the left: the 1P encoder count, the 2P encoder
//           count, the value handed to the CPU, and how many times the CPU
//           read it in the last frame.
//           A small turn that does not register is one of three things, and
//           these four say which: the count not moving (the input never
//           arrived), the count moving but the handed value not (the
//           accumulator never carried), or the handed value moving and the
//           game still not responding (the game wants more than one unit).
wire [31:0] dbg_line = (dy[5:3] == 3'd0) ? dbg_ide
                     : (dy[5:3] == 3'd1) ? {8'h00, dbg_addr}
                     : (dy[5:3] == 3'd2) ? {inp2, inp1, inp0, 8'hFF}  // buttons
                     : (dy[5:3] == 3'd3) ? cpu_cnt    // CPU clock enables
                     : (dy[5:3] == 3'd4) ? wr_cnt     // work RAM writes
                     : (dy[5:3] == 3'd5) ? {joy1[15:0], joy0[15:0]}   // raw 2P / 1P
                     : (dy[5:3] == 3'd6) ? dbg_bgm    // lines missed, sprites / tiles
                     :                     {dial0, dial1, dbg_tt[15:0]};  // turntable

// Always register the per-pixel decision; passing it to arcade_video
// combinationally does not make timing at 96MHz.
//
// The 32 bits to display are registered before the pixel decision too:
// otherwise the CPU register file output reaches the pixel decision through a
// 32-to-1 select and misses 96MHz. The row number (dy) changes slowly, so a clock of
// delay makes no visible difference.
reg [31:0] dbg_line_r = 0;
always @(posedge clk_96) dbg_line_r <= dbg_line;

reg dbg_area = 0, dbg_gap = 0, dbg_bit = 0;

always @(posedge clk_96) if (ce_pix) begin
	// toggled by "Debug overlay" in the OSD
	dbg_area <= status[41] && (hcnt >= DBG_X) && (dx < 10'd256)
	                      && (vcnt >= DBG_Y) && (dy < 10'd64);
	dbg_gap  <= (dx[2:0] == 3'd7) || (dy[2:0] == 3'd7);
	dbg_bit  <= dbg_line_r[5'd31 - dx[7:3]];
end
`else
wire dbg_area = 0, dbg_gap = 0, dbg_bit = 0;
`endif

// The scan position. The on-screen messages use it too, so it is kept
// separately from the debug overlay.
always @(posedge clk_96) if (ce_pix) begin
	hb_d <= hblank;
	if (hblank) hcnt <= 0; else hcnt <= hcnt + 1'd1;
	if (vblank) vcnt <= 0; else if (hblank & ~hb_d) vcnt <= vcnt + 1'd1;
end


//----------------------------------------------------------------------------
// Messages in the top right
//
// On hardware there is no way to tell what just happened, so a short word is
// shown for a few seconds.
//   DISK ... a disk was mounted; the core starts from here
//   DUMP ... dumping work RAM (stays up until it finishes)
//   DONE ... the dump finished
//   LOAD ... blinks until a disk is mounted
// The glyphs are 8x8, drawn at double size. Twelve letters are needed:
// D I S K U M P O N E L A.
//----------------------------------------------------------------------------
reg  [2:0]  msg   = 0;      // 0=off 1=DISK 2=DUMP 3=DONE 4=LOAD
reg  [31:0] msg_t = 0;      // time left; it disappears at 0
localparam MSG_HOLD = 32'd288_000_000;   // 3 seconds at 96MHz

reg img_m_d = 0, b_run_d = 0;
reg [26:0] blink = 0;       // for blinking; the top bit flips every ~0.7s
always @(posedge clk_96) begin
	blink   <= blink + 1'd1;
	img_m_d <= img_mounted[0];
	b_run_d <= b_run;
	if (img_mounted[0] & ~img_m_d) begin msg <= 3'd1; msg_t <= MSG_HOLD; end
	else if (b_run & ~b_run_d)     begin msg <= 3'd2; msg_t <= MSG_HOLD; end
	else if (~b_run & b_run_d)     begin msg <= 3'd3; msg_t <= MSG_HOLD; end
	else if (b_run)                        msg_t <= MSG_HOLD;   // keep it up while dumping
	else if (msg_t != 0)                   msg_t <= msg_t - 1'd1;
	// Blink LOAD until a disk is mounted. A black screen gives no way to tell
	// "broken" from "waiting".
	else if (!dbg_flags[3])                msg   <= 3'd4;
	else                                   msg   <= 3'd0;
end

// The letters of each message; a letter is a 4-bit index
function [3:0] msg_chr(input [2:0] m, input [1:0] i);
	case ({m, i})
		{3'd1, 2'd0}: msg_chr = 4'd0;  // D
		{3'd1, 2'd1}: msg_chr = 4'd1;  // I
		{3'd1, 2'd2}: msg_chr = 4'd2;  // S
		{3'd1, 2'd3}: msg_chr = 4'd3;  // K
		{3'd2, 2'd0}: msg_chr = 4'd0;  // D
		{3'd2, 2'd1}: msg_chr = 4'd4;  // U
		{3'd2, 2'd2}: msg_chr = 4'd5;  // M
		{3'd2, 2'd3}: msg_chr = 4'd6;  // P
		{3'd3, 2'd0}: msg_chr = 4'd0;  // D
		{3'd3, 2'd1}: msg_chr = 4'd7;  // O
		{3'd3, 2'd2}: msg_chr = 4'd8;  // N
		{3'd3, 2'd3}: msg_chr = 4'd9;  // E
		{3'd4, 2'd0}: msg_chr = 4'd10; // L
		{3'd4, 2'd1}: msg_chr = 4'd7;  // O
		{3'd4, 2'd2}: msg_chr = 4'd11; // A
		{3'd4, 2'd3}: msg_chr = 4'd0;  // D
		default:      msg_chr = 4'd15; // blank
	endcase
endfunction

// The glyph shapes: 8 pixels per row, 8 rows from the top
function [7:0] msg_row(input [3:0] c, input [2:0] r);
	case ({c, r})
		{4'd0,3'd0}: msg_row = 8'hF8; {4'd0,3'd1}: msg_row = 8'hCC;
		{4'd0,3'd2}: msg_row = 8'hC6; {4'd0,3'd3}: msg_row = 8'hC6;
		{4'd0,3'd4}: msg_row = 8'hC6; {4'd0,3'd5}: msg_row = 8'hCC;
		{4'd0,3'd6}: msg_row = 8'hF8;
		{4'd1,3'd0}: msg_row = 8'h7C; {4'd1,3'd1}: msg_row = 8'h30;
		{4'd1,3'd2}: msg_row = 8'h30; {4'd1,3'd3}: msg_row = 8'h30;
		{4'd1,3'd4}: msg_row = 8'h30; {4'd1,3'd5}: msg_row = 8'h30;
		{4'd1,3'd6}: msg_row = 8'h7C;
		{4'd2,3'd0}: msg_row = 8'h7C; {4'd2,3'd1}: msg_row = 8'hC6;
		{4'd2,3'd2}: msg_row = 8'h60; {4'd2,3'd3}: msg_row = 8'h38;
		{4'd2,3'd4}: msg_row = 8'h0C; {4'd2,3'd5}: msg_row = 8'hC6;
		{4'd2,3'd6}: msg_row = 8'h7C;
		{4'd3,3'd0}: msg_row = 8'hC6; {4'd3,3'd1}: msg_row = 8'hCC;
		{4'd3,3'd2}: msg_row = 8'hD8; {4'd3,3'd3}: msg_row = 8'hF0;
		{4'd3,3'd4}: msg_row = 8'hD8; {4'd3,3'd5}: msg_row = 8'hCC;
		{4'd3,3'd6}: msg_row = 8'hC6;
		{4'd4,3'd0}: msg_row = 8'hC6; {4'd4,3'd1}: msg_row = 8'hC6;
		{4'd4,3'd2}: msg_row = 8'hC6; {4'd4,3'd3}: msg_row = 8'hC6;
		{4'd4,3'd4}: msg_row = 8'hC6; {4'd4,3'd5}: msg_row = 8'hC6;
		{4'd4,3'd6}: msg_row = 8'h7C;
		{4'd5,3'd0}: msg_row = 8'hC6; {4'd5,3'd1}: msg_row = 8'hEE;
		{4'd5,3'd2}: msg_row = 8'hFE; {4'd5,3'd3}: msg_row = 8'hD6;
		{4'd5,3'd4}: msg_row = 8'hC6; {4'd5,3'd5}: msg_row = 8'hC6;
		{4'd5,3'd6}: msg_row = 8'hC6;
		{4'd6,3'd0}: msg_row = 8'hFC; {4'd6,3'd1}: msg_row = 8'hC6;
		{4'd6,3'd2}: msg_row = 8'hC6; {4'd6,3'd3}: msg_row = 8'hFC;
		{4'd6,3'd4}: msg_row = 8'hC0; {4'd6,3'd5}: msg_row = 8'hC0;
		{4'd6,3'd6}: msg_row = 8'hC0;
		{4'd7,3'd0}: msg_row = 8'h7C; {4'd7,3'd1}: msg_row = 8'hC6;
		{4'd7,3'd2}: msg_row = 8'hC6; {4'd7,3'd3}: msg_row = 8'hC6;
		{4'd7,3'd4}: msg_row = 8'hC6; {4'd7,3'd5}: msg_row = 8'hC6;
		{4'd7,3'd6}: msg_row = 8'h7C;
		{4'd8,3'd0}: msg_row = 8'hC6; {4'd8,3'd1}: msg_row = 8'hE6;
		{4'd8,3'd2}: msg_row = 8'hF6; {4'd8,3'd3}: msg_row = 8'hDE;
		{4'd8,3'd4}: msg_row = 8'hCE; {4'd8,3'd5}: msg_row = 8'hC6;
		{4'd8,3'd6}: msg_row = 8'hC6;
		{4'd9,3'd0}: msg_row = 8'hFE; {4'd9,3'd1}: msg_row = 8'hC0;
		{4'd9,3'd2}: msg_row = 8'hC0; {4'd9,3'd3}: msg_row = 8'hF8;
		{4'd9,3'd4}: msg_row = 8'hC0; {4'd9,3'd5}: msg_row = 8'hC0;
		{4'd9,3'd6}: msg_row = 8'hFE;
		{4'd10,3'd0}: msg_row = 8'hC0; {4'd10,3'd1}: msg_row = 8'hC0;
		{4'd10,3'd2}: msg_row = 8'hC0; {4'd10,3'd3}: msg_row = 8'hC0;
		{4'd10,3'd4}: msg_row = 8'hC0; {4'd10,3'd5}: msg_row = 8'hC0;
		{4'd10,3'd6}: msg_row = 8'hFE;
		{4'd11,3'd0}: msg_row = 8'h7C; {4'd11,3'd1}: msg_row = 8'hC6;
		{4'd11,3'd2}: msg_row = 8'hC6; {4'd11,3'd3}: msg_row = 8'hFE;
		{4'd11,3'd4}: msg_row = 8'hC6; {4'd11,3'd5}: msg_row = 8'hC6;
		{4'd11,3'd6}: msg_row = 8'hC6;
		default:     msg_row = 8'h00;
	endcase
endfunction

// Top right: 4 letters x 16 pixels = 64 wide, 16 tall
localparam MSG_X = 10'd432;
localparam MSG_Y = 10'd8;
wire [9:0] mx = hcnt - MSG_X;
wire [9:0] my = vcnt - MSG_Y;
// Build the 32 bits for this scanline (4 letters x 8 pixels) ahead of time; a
// large case per pixel does not make timing at 96MHz.
reg [31:0] msg_rowbits = 0;
always @(posedge clk_96) msg_rowbits <=
	{ msg_row(msg_chr(msg, 2'd0), my[3:1]),
	  msg_row(msg_chr(msg, 2'd1), my[3:1]),
	  msg_row(msg_chr(msg, 2'd2), my[3:1]),
	  msg_row(msg_chr(msg, 2'd3), my[3:1]) };

// The pixel decision is registered (combinational does not make 96MHz)
reg msg_area = 0, msg_on = 0;
reg [2:0] msg_col = 0;
always @(posedge clk_96) if (ce_pix) begin
	msg_area <= (msg != 0) && !(msg == 3'd4 && blink[26])
	                       && (hcnt >= MSG_X) && (mx < 10'd64)
	                       && (vcnt >= MSG_Y) && (my < 10'd16);
	msg_on   <= msg_rowbits[5'd31 - mx[5:1]];
	msg_col  <= msg;
end

wire [23:0] msg_rgb = msg_on ? (msg_col == 3'd1 ? 24'h40FF40    // DISK green
                              : msg_col == 3'd2 ? 24'hFFD040    // DUMP yellow
                              : msg_col == 3'd4 ? 24'hFF8080    // LOAD red
                              :                   24'h40D0FF)   // DONE cyan
                             : 24'h101010;

// One pixel late, which is invisible in practice
wire [23:0] rgb = msg_area  ? msg_rgb
                : !dbg_area ? rgb_base
                : dbg_gap   ? 24'h000000
                : dbg_bit   ? 24'hFFFFFF : 24'h202060;

arcade_video #(.WIDTH(512), .DW(24)) arcade_video
(
	.*,
	.clk_video (clk_96),
	.ce_pix    (ce_pix),
	.RGB_in    (rgb),
	.HBlank    (hblank),
	.VBlank    (vblank),
	.HSync     (hs),
	.VSync     (vs),
	.fx        (fx)
);

endmodule
