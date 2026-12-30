-- ---------------------------------------------------------------------------
-- DJMain core
--
-- The CPU (TG68K) with all the other blocks wired to it:
--   video    djmain_video (two K056832 layers + 056766 + mixing + palette)
--   sound    two k054539
--   disk     ide + sd_disk
--   fetch    icache (4KB, direct mapped)
--   memory   sdram_arb, 6 ports
--
-- The memory map follows memory_map in MAME's djmain driver:
--   0x000000-0x0FFFFF  program ROM          ... SDRAM, through the i-cache
--   0x400000-0x40FFFF  work RAM, 64KB       ... on-chip
--   0x480000-0x48443F  palette RAM          ... on-chip
--   0x500000-0x57FFFF  wave RAM window 512KB... SDRAM (bank at 0x5D6000)
--   0x580000-0x58003F  K056832 registers
--   0x590000-0x590007  unknown (discarded)
--   0x5A0000-0x5A005F  K055555 priorities
--   0x5B0000-0x5B04FF  sound registers, both chips
--   0x5C0000 / 0x5C8000  inputs
--   0x5D0000 / 0x5D2000  cabinet lamps (not wired; writes are ignored)
--   0x5D4000           video control (bit 15 enables the VBlank interrupt)
--   0x5D6000           wave RAM bank
--   0x5E0000           turntable
--   0x600000-0x601FFF  tile ROM read-through (used by POST)
--   0x801000-0x8017FF  object RAM
--   0x802000-0x802FFF  unknown (discarded)
--   0x803000-0x80309F  object registers
--   0x803800-0x803FFF  sprite ROM read-through (used by POST)
--   0xC00000-0xC01FFF  tile VRAM
--   0xC02000-0xC02047  unknown (discarded)
--   0xF00000-0xF0000F / 0xF4000C-0xF4000F  IDE
-- Pop'n Music 1 exchanges the 0xC00000 and 0xF00000 quarters: the IDE is at
-- 0xC00000 and the tile VRAM at 0xF00000. map_swap selects that.
--
-- VBlank is IRQ4 and the drive is IRQ1.
-- ---------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.sdram_pkg.all;

entity djmain_main is
  generic (
    -- 96MHz / 16MHz, the board's 68EC020 clock. TG68K is not cycle accurate:
    -- one step can complete a whole bus access, where a real 68020 needs
    -- three clocks plus wait states. bus_cyc puts that back.
    CPU_DIV : integer := 6;
    -- Divider used to get through the power-on self test faster. The timing
    -- constraints assume the CPU only advances once every 4 clocks, so this
    -- must not go lower.
    CPU_DIV_FAST : integer := 4;
    -- Phase from reset release to the first vblank. Only matters when matching
    -- MAME instruction by instruction (it varies per boot on real hardware).
    V_START : integer := 0
  );
  port (
    clk    : in  std_logic;
    reset  : in  std_logic;

    -- Inputs, active low (an unpressed bit reads 1)
    inp0, inp1, inp2 : in std_logic_vector(7 downto 0);
    inp3, inp4, inp5 : in std_logic_vector(7 downto 0);
    -- Raw turntable counts (8-bit rotary encoders that wrap from 255 to 0).
    -- The accumulation happens inside the core.
    tt0, tt1         : in std_logic_vector(7 downto 0);

    -- SDRAM
    sd_addr : out std_logic_vector(24 downto 0);
    sd_req  : out std_logic;
    sd_we   : out std_logic;
    sd_long : out std_logic;
    sd_be   : out std_logic_vector(1 downto 0);
    sd_din  : out std_logic_vector(15 downto 0);
    sd_dout : in  std_logic_vector(31 downto 0);
    sd_ack  : in  std_logic;

    -- disk, via hps_io
    hd_lba       : out std_logic_vector(31 downto 0);
    hd_rd        : out std_logic;
    hd_ack       : in  std_logic;
    hd_buff_dout : in  std_logic_vector(15 downto 0);
    hd_buff_wr   : in  std_logic;
    img_mounted  : in  std_logic;
    img_size     : in  std_logic_vector(63 downto 0);

    -- While fast_boot is high the CPU runs faster, to get through the
    -- power-on self test. The timing constraints assume the CPU only advances
    -- once every 4 clocks, so CPU_DIV_FAST must not go lower.
    fast_boot    : in  std_logic := '0';
    -- Address of the power-on memory test routine, 0 for none. While
    -- fast_boot is high, instruction fetches of its first two words return
    -- moveq #0,D7 / rts, so the test reports a pass at once. Only fetches
    -- are changed, so the ROM checksum still reads the real ROM. Each word is
    -- replaced only when the ROM holds the routine's own word there (48E7,
    -- E0E0); an address that points at another movem.l with a different mask
    -- would still break, so the address must be the routine's.
    post_skip    : in  std_logic_vector(23 downto 0) := (others => '0');

    -- The judgement window table; see rtl/judge_table.vhd
    judge_mode   : in  std_logic_vector(1 downto 0) := "00";
    judge_extra  : in  std_logic_vector(1 downto 0) := "00";
    judge_clear  : in  std_logic := '0';
    judge_we     : in  std_logic := '0';
    judge_data   : in  std_logic_vector(15 downto 0) := (others => '0');
    -- Slows the CPU down. The value is how many extra clocks of the 96MHz
    -- reference each CPU step takes, in units of 1/256 of a clock: the low 8
    -- bits go into an accumulator and the high 4 bits are added to every step,
    -- so each step takes cpu_trim/256 clocks more (3072 adds 12 clocks).
    -- The top level leaves it at 0.
    cpu_trim     : in  std_logic_vector(11 downto 0) := (others => '0');
    -- Goes high the first time the CPU reads the IDE data register and stays
    -- there. The level above uses it as the sign that the self test is over
    -- and the disk is being read.
    ide_read     : out std_logic;
    -- ROM / disk pairing check: the CRC32 of raw sector 0 of the expected
    -- disk, supplied by <rom index="1"> in the MRA. 0 disables the check.
    disk_crc_exp : in  std_logic_vector(31 downto 0) := (others => '0');
    disk_bad     : out std_logic;
    -- 1 exchanges the 0xC00000 and 0xF00000 quarters, which is where Pop'n
    -- Music 1 keeps the IDE and the tile VRAM. See cpu_addr below.
    map_swap     : in  std_logic := '0';
    -- ATA security, passed to the IDE block as is; see rtl/ide.vhd
    sec_req      : in  std_logic := '0';
    key_valid    : in  std_logic := '0';
    ata_key      : in  std_logic_vector(255 downto 0) := (others => '0');

    -- For diagnosis on real hardware: outputs that exist only to be shown on
    -- screen
    dbg_crc      : out std_logic_vector(31 downto 0);  -- the CRC actually computed
    dbg_addr     : out std_logic_vector(23 downto 0);  -- address the CPU is on
    dbg_flags    : out std_logic_vector(7 downto 0);
    -- The last value written to 0x5D6000. The ROM's error handler writes a
    -- munged exception vector number there, so it says which exception hit.
    dbg_err      : out std_logic_vector(15 downto 0);
    -- A port for reading work RAM from outside. While dbg_wram_rd is high the
    -- RAM is addressed from here instead of from the CPU. It borrows the CPU's
    -- read port, so only use it while the CPU is halted.
    dbg_wram_a   : in  std_logic_vector(14 downto 0) := (others => '0');
    dbg_wram_rd  : in  std_logic := '0';
    dbg_wram_q   : out std_logic_vector(15 downto 0);
    -- High on the clock the CPU writes work RAM; a sign of life
    dbg_wr       : out std_logic;
    -- The bus state machine's current state, to see if it is stuck waiting
    dbg_bst      : out std_logic_vector(2 downto 0);
    -- The clock on which the CPU advances; counting it says whether it runs
    dbg_ce       : out std_logic;
    -- instruction cache hits and misses
    dbg_hit      : out std_logic_vector(31 downto 0);
    dbg_miss     : out std_logic_vector(31 downto 0);
    -- The last address and word the i-cache returned; comparable with the program ROM
    dbg_ic_a     : out std_logic_vector(23 downto 0);
    dbg_ic_d     : out std_logic_vector(15 downto 0);
    -- One word of instruction arrived; used to record the sequence right after
    -- reset
    dbg_ic_v     : out std_logic;
    -- The value read for exception vector 28 (IRQ4) at 0x70/0x72, and how
    -- many times 0x70 was fetched
    dbg_v70h     : out std_logic_vector(15 downto 0);
    dbg_v70l     : out std_logic_vector(15 downto 0);
    dbg_n70      : out std_logic_vector(15 downto 0);
    dbg_din      : out std_logic_vector(15 downto 0);
    dbg_trap     : out std_logic;
    -- VBlank count
    dbg_vblcnt   : out std_logic_vector(31 downto 0);
    -- Lines that missed their scanline: high 16 bits sprites, low 16 tiles
    dbg_bgm      : out std_logic_vector(31 downto 0);
    -- Turntable:
    --   15..8 the value handed to the CPU, 7..0 how many times the CPU read it
    --   in the last frame
    dbg_tt       : out std_logic_vector(31 downto 0);
    -- How long after the vertical blank interrupt the game gets round to
    -- reading the inputs, in CPU ticks. High 16 bits the worst frame seen,
    -- low 16 the last frame. This says how much later a key is judged here
    -- than on a board running the CPU twice as fast: half of this figure.
    dbg_lat      : out std_logic_vector(31 downto 0);
    dbg_trapcnt  : out std_logic_vector(31 downto 0);
    dbg_vctl     : out std_logic_vector(15 downto 0);
    -- IDE state, from the top:
    --   31..24 the last command issued
    --   23..16 how many commands were issued
    --   15.. 8 how many drive interrupts fired
    --    7.. 0 the STATUS the CPU last read
    dbg_ide      : out std_logic_vector(31 downto 0);
    -- The value read for vector 25 (the drive interrupt). If this is corrupt,
    -- the interrupt jumps somewhere random.
    dbg_v64      : out std_logic_vector(31 downto 0);
    -- whether the CPU is out of reset
    dbg_run      : out std_logic;
    -- The title tune. High 16 bits: how many vblanks passed between the
    -- key-on (0x214) and the key-off-everything (0xFF to 0x215) of sound
    -- chip 0. Low 16 bits: how many VBlank interrupts the CPU accepted in that
    -- same span. MAME 0.289: both 1121, one interrupt per frame.
    dbg_bgmspan  : out std_logic_vector(31 downto 0);
    -- Where sound chip 0's channel 0 hit the end marker, and what it read
    -- there. See dbg_koff_pos in k054539.vhd.
    dbg_koff     : out std_logic_vector(55 downto 0);
    -- How many CPU steps (cpu_ce) the title tune lasted, over the same span
    -- dbg_bgmspan counts in frames. With bus_cyc set, a step that touches
    -- memory lasts several ticks, so steps are not a fixed length of time.
    dbg_bgmcpu   : out std_logic_vector(31 downto 0);

    -- How much of a frame the CPU actually spends working. The game is driven
    -- by the VBlank interrupt: it wakes on IRQ4, does one frame's worth of
    -- work, and then sits at 0x001BEC, which holds 0x60FE, a branch to itself.
    -- So the steps from taking IRQ4 to the first fetch of 0x001BEC are the
    -- work, and everything after it is idle. The high half is the largest such
    -- figure seen, the low half the most recent one.
    dbg_work     : out std_logic_vector(31 downto 0);
    -- The title tune is not timed in seconds; it is a count of sleeps. The
    -- routine fades in over 32 rounds, then goes round a loop 1024 times
    -- (0x1BD02, the ROM compares against #$400), then fades out over 32
    -- rounds, and only then asks the sound task to stop. The vertical blank
    -- count at which each part is entered, MAME 0.289: 5153 / 5217 / 6241 /
    -- 6273.
    dbg_sect1    : out std_logic_vector(31 downto 0);  -- pass counts: 0x1BC14 & 0x1BD34
    dbg_sect2    : out std_logic_vector(31 downto 0);  -- pass counts: 0x1BD90 & 0x1BD02
    dbg_sect3    : out std_logic_vector(31 downto 0);  -- vblank of first pass: 0x1BC14 & 0x1BD90

    -- The first 16 key-on and key-off writes of the title tune, each as the
    -- frame it happened on counted from the start of the tune, the register
    -- (0x14 for key-on, 0x15 for key-off) and the byte written.
    dbg_kon_a    : in  std_logic_vector(4 downto 0) := (others => '0');
    dbg_kon_q    : out std_logic_vector(31 downto 0);

    -- How far channel 0 had got through the wave at three points of the tune,
    -- counted in frames from its first key-on. MAME 0.289 measured:
    -- frame 47 = 0x59168A, 547 = 0x64B0A2, 1121 = 0x71FCE0, advancing 1517.2
    -- bytes a frame.
    dbg_pos47    : out std_logic_vector(23 downto 0);
    dbg_pos547   : out std_logic_vector(23 downto 0);
    dbg_pos1121  : out std_logic_vector(23 downto 0);

    -- The first four times a channel stops itself on the wave's end marker,
    -- each as the frame counted from the start of the tune, the channel, the
    -- position it stopped at and the loop address that says which sample it
    -- was. MAME 0.289 never does this during the tune.
    dbg_kev_a    : in  std_logic_vector(1 downto 0) := "00";
    dbg_kev_q    : out std_logic_vector(63 downto 0);

    -- Where inside the tune each of its three loops starts, as frames counted
    -- from the first key-on. The fade out writes the channel volume down to
    -- zero over its 32 rounds, so a fade that starts early silences the voice
    -- while the wave is still playing. MAME 0.289: fade in at -2, the 1024 loop at
    -- 64, fade out at 1087, stop at 1119.
    dbg_split    : out std_logic_vector(47 downto 0);

    -- Where the SDRAM's turns went, per port, and how often the CPU was
    -- promoted past the video ports. See dbg_turns in sdram_arb.vhd.
    dbg_arb_a    : in  std_logic_vector(2 downto 0) := "000";
    dbg_arb_q    : out std_logic_vector(31 downto 0);
    dbg_promo    : out std_logic_vector(31 downto 0);
    -- 1 bypasses the instruction cache (for diagnosis)
    no_icache    : in  std_logic := '0';
    -- 1 locks everyone but the CPU out of the SDRAM (for diagnosis)
    solo_cpu     : in  std_logic := '0';
    -- 1 halts only the CPU, leaving video and sound running (for diagnosis)
    halt_cpu     : in  std_logic := '0';
    -- While high, the CPU is frozen with its state intact (this is not a
    -- reset). Hold it while a dump has borrowed the work RAM read port: a
    -- running CPU would read data from the wrong address, which can clobber
    -- the interrupt enable bit so that VBlank interrupts never come back.
    pause_cpu    : in  std_logic := '0';
    -- While 1, the whole game is held still: the CPU stops where it is and the
    -- 48kHz tick stops, so no more audio samples are produced. Video keeps
    -- running, so the last frame stays on screen. This is what the OSD uses.
    pause        : in  std_logic := '0';
    -- CPU rate: 0 = full, 1 = half, 2 = quarter
    cpu_slow     : in  std_logic_vector(1 downto 0) := "00";
    -- CPU tick rate: "00" = 16MHz, "01" = 8MHz, "10" = 4MHz
    cpu_rate     : in  std_logic_vector(1 downto 0) := "00";
    -- 0: every step takes one tick. 1..4: a step that reads or writes memory
    -- takes 2 + bus_cyc ticks (3..6), like a real 68020 bus cycle of three
    -- clocks plus wait states; steps that do not touch the bus take one.
    -- On 2nd MIX at 16MHz the title tune's last vocal phrase is cut off with
    -- three ticks and plays to the end with four, i.e. one wait state.
    bus_cyc      : in  std_logic_vector(2 downto 0) := "010";
    -- The i-cache's SDRAM port: the address sent and the data received, raw
    dbg_ia       : out std_logic_vector(24 downto 0);
    dbg_id       : out std_logic_vector(31 downto 0);
    dbg_iv       : out std_logic;

    -- video
    ce_pix : out std_logic;
    vid_r  : out std_logic_vector(7 downto 0);
    vid_g  : out std_logic_vector(7 downto 0);
    vid_b  : out std_logic_vector(7 downto 0);
    hs     : out std_logic;
    vs     : out std_logic;
    hblank : out std_logic;
    vblank : out std_logic;

    -- audio
    aud_l : out std_logic_vector(15 downto 0);
    aud_r : out std_logic_vector(15 downto 0)
  );
end entity;

architecture rtl of djmain_main is

  -- where things live in the SDRAM
  constant BASE_PRG  : integer := 16#0000000#;
  -- Program ROM of up to 4MB: CPU 0x100000-0x3FFFFF is at SDRAM 0x500000. 0x40
  -- is the difference in units of 64KB. The stock ROMs are 1MB; in MAME their
  -- games read nothing here from boot into the first screens of a game.
  constant PRGX_OFS  : unsigned(23 downto 16) := x"40";
  constant BASE_SPR  : integer := 16#0100000#;
  constant BASE_TILE : integer := 16#0800000#;
  constant BASE_WAVE : integer := 16#1000000#;

  -- Byte index for the ROM read-through, the same expression as MAME's
  -- v_rom_r / obj_rom_r. In MAME a set bit of mem_mask means "leave that byte
  -- alone", and ACCESSING_MSB32 in v_rom_r asks whether the first byte of the
  -- 32-bit word was read, which on a 16-bit bus is the same as asking whether
  -- nUDS is asserted. Looking only at addr(1) would make the POST test that
  -- reads odd bytes get even ones.
  function tb_calc(a : std_logic_vector; bank : std_logic_vector;
                   vc5 : std_logic; uds : std_logic) return integer is
    variable t : integer;
  begin
    t := (to_integer(unsigned(a(12 downto 0))) / 4) * 2
         + to_integer(unsigned(bank)) * 16#2000#;
    if uds = '1'  then t := t + 1;        end if;   -- the first byte was not read
    if vc5 = '1'  then t := t + 16#1000#; end if;
    return t;
  end function;

  -- obj_rom_r adds 2 for the low word and 1 when the leading lane was read
  function sb_calc(a : std_logic_vector; bank : std_logic_vector;
                   uds : std_logic) return integer is
    variable v : integer;
  begin
    v := ((to_integer(unsigned(a(10 downto 0))) / 4)
          + to_integer(unsigned(bank)) * 16#200#) * 4;
    if a(1) = '1' then v := v + 2; end if;
    if uds  = '0' then v := v + 1; end if;
    return v;
  end function;

  -- CPU
  signal cpu_ce    : std_logic := '0';
  -- A copy of cpu_ce for the CPU alone. cpu_ce fans out to 118 places and took
  -- 2.2ns to reach the CPU, out of the 10.4ns a 96MHz period allows. With its
  -- own copy the placer can put it right next to the CPU. Without preserve,
  -- the two are merged back into one register holding the same value.
  signal cpu_ce_cpu : std_logic := '0';
  attribute preserve : boolean;
  attribute preserve of cpu_ce_cpu : signal is true;
  signal nReset    : std_logic := '0';
  signal data_in   : std_logic_vector(15 downto 0) := (others => '0');
  signal addr_out  : std_logic_vector(31 downto 0);
  signal data_write: std_logic_vector(15 downto 0);
  signal nWr, nUDS, nLDS : std_logic;
  signal busstate  : std_logic_vector(1 downto 0);
  signal ipl       : std_logic_vector(2 downto 0) := "111";
  signal trap_ack  : std_logic;
  signal trap_prev : std_logic := '0';

  -- arbiter
  signal p_addr : addr_arr := (others => (others => '0'));
  signal p_req  : std_logic_vector(NPORT-1 downto 0) := (others => '0');
  signal p_we   : std_logic_vector(NPORT-1 downto 0) := (others => '0');
  signal p_long : std_logic_vector(NPORT-1 downto 0) := (others => '0');
  signal p_be   : std_logic_vector(2*NPORT-1 downto 0) := (others => '1');
  signal p_din  : d16_arr := (others => (others => '0'));
  signal p_dout : d32_arr;
  signal p_ack  : std_logic_vector(NPORT-1 downto 0);
  signal arb_turns : d32_arr;
  signal arb_promo : std_logic_vector(31 downto 0);

  -- debug counters
  signal vbl_cnt_r  : unsigned(31 downto 0) := (others => '0');
  signal lat_arm    : std_logic := '0';
  signal lat_max    : unsigned(15 downto 0) := (others => '0');
  signal lat_last   : unsigned(15 downto 0) := (others => '0');
  signal tt_rd_cnt  : unsigned(7 downto 0) := (others => '0');
  signal tt_rd_last : unsigned(7 downto 0) := (others => '0');
  signal trap_cnt_r : unsigned(31 downto 0) := (others => '0');
  signal v70h_r : std_logic_vector(15 downto 0) := (others => '0');
  signal v70l_r : std_logic_vector(15 downto 0) := (others => '0');
  signal n70_r  : unsigned(15 downto 0) := (others => '0');
  -- instruction cache
  signal ic_addr : std_logic_vector(23 downto 0) := (others => '0');
  signal ic_req  : std_logic := '0';
  signal ic_dout : std_logic_vector(15 downto 0);
  signal ic_ack  : std_logic;
  signal icm_addr : std_logic_vector(23 downto 0);
  signal icm_req  : std_logic;
  signal ic_hit, ic_miss : std_logic_vector(31 downto 0);

  -- work RAM, 64KB
  type wram_t is array (0 to 32767) of std_logic_vector(15 downto 0);
  signal wram : wram_t;
  -- On-chip RAM (M10K) takes a clock to read. Reading the array and using the
  -- value within the same clock is not recognised as RAM, and the tool builds
  -- a pile of flip-flops that does not fit. So the address is driven and _q is
  -- taken on the next clock.
  signal wram_q  : std_logic_vector(15 downto 0) := (others => '0');
  signal wram_fix : std_logic_vector(15 downto 0);   -- wram_q through the judgement table
  signal wram_ra : integer range 0 to 32767 := 0;
  signal wram_wa : integer range 0 to 32767 := 0;
  signal wram_wd : std_logic_vector(15 downto 0) := (others => '0');
  signal wram_we : std_logic_vector(1 downto 0) := "00";

  -- ports to the video side
  signal treg_addr : std_logic_vector(4 downto 0)  := (others => '0');
  signal treg_din  : std_logic_vector(15 downto 0) := (others => '0');
  signal treg_we   : std_logic := '0';
  signal vram_addr : std_logic_vector(11 downto 0) := (others => '0');
  signal vram_din  : std_logic_vector(15 downto 0) := (others => '0');
  signal vram_dout : std_logic_vector(15 downto 0);
  signal vram_we   : std_logic := '0';
  signal vram_be   : std_logic_vector(1 downto 0) := "11";
  signal obj_addr  : std_logic_vector(9 downto 0)  := (others => '0');
  signal obj_din   : std_logic_vector(15 downto 0) := (others => '0');
  signal obj_dout  : std_logic_vector(15 downto 0);
  signal obj_we    : std_logic := '0';
  signal obj_be    : std_logic_vector(1 downto 0) := "11";
  signal pal_addr  : std_logic_vector(12 downto 0) := (others => '0');
  signal pal_din   : std_logic_vector(23 downto 0) := (others => '0');
  signal pal_we    : std_logic := '0';
  signal vbl_irq   : std_logic;

  signal trom_addr : std_logic_vector(20 downto 0);
  signal srom_addr : std_logic_vector(19 downto 0);   -- sprite ROM 4MB (0x100000-0x4FFFFF)
  signal trom_req, trom_ack, srom_req, srom_ack : std_logic;

  -- The palette is read and written 32 bits at a time, so keep the high 16
  -- bits as well
  type palhi_t is array (0 to 4367) of std_logic_vector(15 downto 0);
  signal palhi : palhi_t;
  signal palhi_q : std_logic_vector(15 downto 0) := (others => '0');
  signal pallo_q : std_logic_vector(15 downto 0) := (others => '0');
  signal pal_ra  : integer range 0 to 4367 := 0;
  signal pal_wa  : integer range 0 to 4367 := 0;
  signal pal_wd  : std_logic_vector(15 downto 0) := (others => '0');
  signal palhi_we, pallo_we : std_logic_vector(1 downto 0) := "00";
  signal pal_be  : std_logic_vector(2 downto 0) := "111";
  type pallo_t is array (0 to 4367) of std_logic_vector(15 downto 0);
  signal pallo : pallo_t;

  -- A copy of the K056832 registers, for reads and for the ROM read-through
  -- bank
  type treg_t is array (0 to 31) of std_logic_vector(15 downto 0);
  signal tregs : treg_t := (others => (others => '0'));
  -- object registers
  type oreg_t is array (0 to 79) of std_logic_vector(15 downto 0);
  signal oregs : oreg_t := (others => (others => '0'));
  -- K055555
  type k5_t is array (0 to 47) of std_logic_vector(15 downto 0);
  signal k5regs : k5_t := (others => (others => '0'));

  signal v_ctrl   : std_logic_vector(15 downto 0) := (others => '0');
  signal snd_bank : std_logic_vector(4 downto 0)  := (others => '0');
  signal err_val  : std_logic_vector(15 downto 0) := (others => '0');
  signal tt_sel   : std_logic := '0';

  -- Turntable (rtl/turntable.vhd); the read strobe goes out one clock before
  -- the value is used
  signal tt_rd  : std_logic := '0';
  signal tt_pos : std_logic_vector(7 downto 0);
  signal vb_pending : std_logic := '0';
  -- The vblank counts at which the title tune started and stopped
  signal bgm_on  : unsigned(15 downto 0) := (others => '0');
  signal bgm_off : unsigned(15 downto 0) := (others => '0');
  -- Lines that missed their scanline, [0] = tiles, [1] = sprites
  signal vid_ovf   : std_logic_vector(1 downto 0);
  signal ovf_t_cnt : unsigned(15 downto 0) := (others => '0');
  signal ovf_s_cnt : unsigned(15 downto 0) := (others => '0');

  -- How many VBlank interrupts (IRQ4) the CPU took over the same span. If it
  -- disagrees with the vblank count, interrupts are being taken twice.
  signal irq4_cnt : unsigned(15 downto 0) := (others => '0');
  signal irq4_on  : unsigned(15 downto 0) := (others => '0');
  signal irq4_off : unsigned(15 downto 0) := (others => '0');
  type koff_pos_t is array (0 to 1) of std_logic_vector(23 downto 0);
  type koff_val_t is array (0 to 1) of std_logic_vector(15 downto 0);
  type koff_ch_t  is array (0 to 1) of std_logic_vector(3 downto 0);
  type koff_cnt_t is array (0 to 1) of std_logic_vector(7 downto 0);
  signal koff_pos : koff_pos_t;
  signal koff_val : koff_val_t;
  signal koff_ch  : koff_ch_t;
  signal koff_cnt : koff_cnt_t;

  -- free-running count of CPU steps, and the value at each end of the tune
  signal cpu_tick : unsigned(31 downto 0) := (others => '0');
  signal cpu_on   : unsigned(31 downto 0) := (others => '0');
  signal cpu_off  : unsigned(31 downto 0) := (others => '0');

  -- work / idle split, see dbg_work
  signal work_start : unsigned(31 downto 0) := (others => '0');
  signal work_arm   : std_logic := '0';
  signal work_last  : unsigned(15 downto 0) := (others => '0');
  signal work_max   : unsigned(15 downto 0) := (others => '0');

  -- the four parts of the title tune, see dbg_sect1
  type sect_cnt_t is array (0 to 3) of unsigned(15 downto 0);
  signal sect_cnt  : sect_cnt_t := (others => (others => '0'));
  signal sect_prev : std_logic_vector(3 downto 0) := "0000";
  signal sect_f1   : unsigned(15 downto 0) := (others => '0');
  signal sect_f4   : unsigned(15 downto 0) := (others => '0');

  -- the key-on / key-off log, see dbg_kon_q
  type kon_t is array (0 to 15) of std_logic_vector(31 downto 0);
  signal kon_log : kon_t := (others => (others => '0'));
  signal kon_n   : unsigned(4 downto 0) := (others => '0');
  signal pos47   : unsigned(23 downto 0) := (others => '0');
  signal pos547  : unsigned(23 downto 0) := (others => '0');
  signal pos1121 : unsigned(23 downto 0) := (others => '0');
  type pos0_arr is array (0 to 1) of std_logic_vector(23 downto 0);
  signal pos0_all : pos0_arr;
  type kev_t is array (0 to 3) of std_logic_vector(63 downto 0);
  signal kev_log : kev_t := (others => (others => '0'));
  signal kev_n   : unsigned(2 downto 0) := (others => '0');
  signal spl_l1  : unsigned(15 downto 0) := (others => '0');
  signal spl_l0  : unsigned(15 downto 0) := (others => '0');
  signal spl_l2  : unsigned(15 downto 0) := (others => '0');
  signal spl_seen : std_logic_vector(2 downto 0) := "000";
  type kev24_arr is array (0 to 1) of std_logic_vector(23 downto 0);
  signal kev_ev  : std_logic_vector(1 downto 0);
  signal kev_st  : kev24_arr;

  -- Which part of the tune we are in. The span has to be the first key-on to
  -- the first key-off-everything after it, and then stay put: the title tune
  -- is followed by more key-ons (a sound effect 70 frames later, in MAME), and
  -- overwriting on each one would leave a number measured across two
  -- different events. Measured in MAME: key-on at frame 5153, key-off at 6274,
  -- and another key-on at 6347.
  signal bgm_run  : std_logic := '0';   -- between the two
  signal bgm_done : std_logic := '0';   -- measured, now frozen

  -- MAME asserts the drive interrupt with HOLD_LINE, i.e. it clears itself
  -- once the CPU takes it. Feeding ide_irq straight to IPL means it is taken
  -- again every time the handler returns, eating the stack until the CPU runs
  -- away.
  signal ide_pending : std_logic := '0';
  signal ide_irq_q   : std_logic := '0';
  -- While dumping, the work RAM read port is borrowed, so on the first clock
  -- after pause is released it still holds the dump's data. Handing that to
  -- the CPU corrupts exactly one word, so wait one extra clock before running.
  signal pause_q : std_logic := '0';
  -- either reason to hold the CPU still
  signal pause_all : std_logic;

  -- sound
  type s8_arr  is array (0 to 1) of std_logic_vector(7 downto 0);
  signal s_addr : std_logic_vector(9 downto 0) := (others => '0');
  signal s_din  : s8_arr := (others => (others => '0'));
  signal s_we   : std_logic_vector(1 downto 0) := "00";
  signal s_re   : std_logic := '0';

  type s16_arr is array (0 to 1) of std_logic_vector(15 downto 0);
  type s24_arr is array (0 to 1) of std_logic_vector(23 downto 0);
  signal s_dout : s8_arr;
  signal w_addr : s24_arr;
  signal w_req, w_ack : std_logic_vector(1 downto 0);
  signal w_data : std_logic_vector(31 downto 0);
  signal o_l, o_r : s16_arr;
  signal o_valid  : std_logic_vector(1 downto 0);
  signal sample_tick : std_logic := '0';
  signal wave_inv : std_logic := '0';

  -- IDE
  signal a_sel : std_logic_vector(2 downto 0) := (others => '0');
  signal a_alt : std_logic := '0';
  signal a_din : std_logic_vector(15 downto 0) := (others => '0');
  signal a_dout: std_logic_vector(15 downto 0);
  signal a_we, a_re : std_logic := '0';
  signal ide_seen   : std_logic := '0';
  signal ide_irq : std_logic;
  -- IDE monitor for dbg_ide: commands issued and interrupts raised
  signal ide_irq_d   : std_logic := '0';
  signal v64h_r, v64l_r : std_logic_vector(15 downto 0) := (others => '0');
  signal ide_cmd_r   : std_logic_vector(7 downto 0) := (others => '0');
  signal ide_cmdc_r  : unsigned(7 downto 0) := (others => '0');
  signal ide_irqc_r  : unsigned(7 downto 0) := (others => '0');
  signal ide_stat_r  : std_logic_vector(7 downto 0) := (others => '0');
  signal d_lba : std_logic_vector(27 downto 0);
  signal d_req, d_wr, d_done : std_logic;
  signal d_data : std_logic_vector(15 downto 0);
  signal hd_mounted : std_logic;

  -- between disk_check and sd_disk
  signal e_lba : std_logic_vector(27 downto 0);
  signal e_req, e_wr, e_done : std_logic;
  signal e_data : std_logic_vector(15 downto 0);
  signal chk_done, chk_bad : std_logic;

  -- Bus sequencing
  --
  -- BS_SETTLE is the point of this. Raising clkena_in does not put the new
  -- address and busstate out until the following clock; looking straight away
  -- reads the previous values, concludes "no bus access needed", and memory is
  -- never read again.
  --
  -- BS_HOLD only means "the data is ready, but wait to keep the CPU at its rate".
  -- Dropping to BS_FAST instead lets the internal RAM multiplexer overwrite
  -- data_in and every instruction comes back as 0.
  type bus_t is (BS_SETTLE, BS_IDLE, BS_WAIT_IC, BS_WAIT_SD, BS_FAST, BS_HOLD);
  signal bstate : bus_t := BS_SETTLE;
  signal cdiv   : integer range 0 to CPU_DIV*4*9+16 := 0;   -- bus_lim + up to 16 extra
  -- the fractional trim: accumulator, and whether this step gets an extra clock
  signal trim_acc   : unsigned(7 downto 0) := (others => '0');
  signal trim_extra : integer range 0 to 16 := 0;
  signal cdiv_lim   : integer range 0 to CPU_DIV*4*9+16 := CPU_DIV-1;
  -- advance the CPU one step when cdiv reaches this
  signal cdiv_max : integer range 0 to CPU_DIV*4-1 := CPU_DIV-1;
  -- the step now in progress reads or writes memory (see bus_cyc)
  signal bus_step : std_logic := '0';
  -- the step now in progress is an instruction fetch (see post_skip)
  signal fetch_step : std_logic := '0';
  signal bus_lim  : integer range 0 to CPU_DIV*4*9 := 0;
  signal fastq  : integer range 0 to 3 := 0;
  -- Carries "which byte of the ROM" into the next state, for read-through
  signal ridx_s : integer := 0;
  -- The CPU's data port. Never drive an arbiter port from both a process and
  -- a concurrent assignment: the resolved value becomes X and every read comes
  -- back as 0.
  --
  -- The SDRAM address is computed ahead of time. Its inputs (addr_out and the
  -- registers) are already settled when the bus cycle starts, so there is no
  -- need to compute it inside the state machine; doing so creates a path of
  -- "decide the state, then build the address" that is too long for one clock.
  signal cand_wave : std_logic_vector(24 downto 0);
  signal cand_tile : std_logic_vector(24 downto 0);
  signal cand_spr  : std_logic_vector(24 downto 0);
  signal tbyi      : integer;
  signal sbyi      : integer;
  signal cd_addr : std_logic_vector(24 downto 0) := (others => '0');
  signal cd_req  : std_logic := '0';
  signal cd_we   : std_logic := '0';
  signal cd_long : std_logic := '0';
  signal cd_din  : std_logic_vector(15 downto 0) := (others => '0');
  signal cd_be   : std_logic_vector(1 downto 0) := "11";

  -- Which quarter the IDE and the tile VRAM live in is not the same for every
  -- game on this board. beatmania and Pop'n Music 2 put the tile VRAM at
  -- 0xC00000 and the IDE at 0xF00000; Pop'n Music 1 has the two the other way
  -- round. Nothing else in the map moves, so exchanging the top nibble of the
  -- address is all that is needed, and the decode below stays written the one
  -- way. Measured with the MAME 0.289 debugger's "map" command on popn1a and
  -- bm2ndmix.
  function cpu_addr (v : std_logic_vector(23 downto 0); swap : std_logic)
    return unsigned is
    variable a : unsigned(23 downto 0);
  begin
    a := unsigned(v);
    if swap = '1' then
      if    a(23 downto 20) = "1100" then a(23 downto 20) := "1111";
      elsif a(23 downto 20) = "1111" then a(23 downto 20) := "1100";
      end if;
    end if;
    return a;
  end function;

begin

  -- The offset within each window is just the low bits of the address. Using a
  -- subtraction instead would go negative while outside the window.
  --   wave RAM             0x500000-0x57FFFF -> low 19 bits
  --   tile read-through    0x600000-0x601FFF -> low 13 bits
  --   sprite read-through  0x803800-0x803FFF -> low 11 bits
  --
  -- These addresses are prepared combinationally. Registering them would put
  -- them one clock behind addr_out, and BS_IDLE would read the SDRAM with the
  -- address of the previous bus cycle. They are only shifts and adds, so
  -- combinational logic is enough.
  cand_wave <= std_logic_vector(
    to_unsigned(BASE_WAVE, 25)
    or resize(to_unsigned(to_integer(unsigned(snd_bank)) * 16#80000#, 24)
              + resize(unsigned(addr_out(18 downto 0)), 24), 25));

  -- Tile ROM read-through, used by the POST. As in MAME's v_rom_r, one 32-bit
  -- word maps to two bytes of ROM.
  tbyi <= tb_calc(addr_out, tregs(26), v_ctrl(5), nUDS);
  cand_tile <= std_logic_vector(to_unsigned(BASE_TILE, 25)
                                + to_unsigned((tbyi / 4) * 4, 25));

  -- sprite ROM read-through, used by the POST
  sbyi <= sb_calc(addr_out, oregs(20), nUDS);
  cand_spr <= std_logic_vector(to_unsigned(BASE_SPR, 25)
                               + to_unsigned((sbyi / 4) * 4, 25));

  -- The RAM read address comes straight from the CPU's address; the read
  -- completes during the clock BS_FAST waits.
  wram_ra <= to_integer(unsigned(dbg_wram_a)) when dbg_wram_rd = '1'
             else to_integer(unsigned(addr_out(15 downto 1)));
  dbg_wram_q <= wram_q;

  judge : entity work.judge_table
    port map (
      clk => clk, reset => reset,
      mode => judge_mode, extra => judge_extra,
      clear => judge_clear, load_we => judge_we, load_data => judge_data,
      snoop_we => wram_we, snoop_addr => wram_wa, snoop_data => wram_wd,
      addr => addr_out(15 downto 1), din => wram_q, dout => wram_fix
    );

  dbg_wr   <= '1' when wram_we /= "00" else '0';
  -- Count only while the CPU really runs. With nReset low the bus timing
  -- still ticks, so counting that would increment while it is stopped.
  dbg_ce   <= cpu_ce and nReset;
  dbg_hit  <= ic_hit;
  dbg_miss <= ic_miss;

  dbg_v70h <= v70h_r;
  dbg_v70l <= v70l_r;
  dbg_n70  <= std_logic_vector(n70_r);
  dbg_din  <= data_in;
  dbg_trap <= trap_ack;
  dbg_vblcnt  <= std_logic_vector(vbl_cnt_r);
  dbg_bgmspan <= std_logic_vector(bgm_off - bgm_on)
               & std_logic_vector(irq4_off - irq4_on);
  dbg_koff    <= koff_cnt(0) & koff_ch(0) & "0000"
               & koff_pos(0) & koff_val(0);
  dbg_bgmcpu  <= std_logic_vector(cpu_off - cpu_on);
  dbg_work    <= std_logic_vector(work_max) & std_logic_vector(work_last);
  dbg_sect1   <= std_logic_vector(sect_cnt(0)) & std_logic_vector(sect_cnt(1));
  dbg_sect2   <= std_logic_vector(sect_cnt(3)) & std_logic_vector(sect_cnt(2));
  dbg_sect3   <= std_logic_vector(sect_f1) & std_logic_vector(sect_f4);
  dbg_kon_q   <= kon_log(to_integer(unsigned(dbg_kon_a(3 downto 0))));
  dbg_pos47   <= std_logic_vector(pos47);
  dbg_pos547  <= std_logic_vector(pos547);
  dbg_pos1121 <= std_logic_vector(pos1121);
  dbg_kev_q   <= kev_log(to_integer(unsigned(dbg_kev_a)));
  dbg_split   <= std_logic_vector(spl_l1) & std_logic_vector(spl_l0)
               & std_logic_vector(spl_l2);
  dbg_arb_q   <= arb_turns(to_integer(unsigned(dbg_arb_a)) mod NPORT);
  dbg_promo   <= arb_promo;

  -- High 16 bits = sprite lines that missed their scanline, low 16 bits =
  -- tile lines that missed theirs.
  dbg_bgm <= std_logic_vector(ovf_s_cnt) & std_logic_vector(ovf_t_cnt);
  dbg_lat <= std_logic_vector(lat_max) & std_logic_vector(lat_last);
  dbg_tt(31 downto 16) <= (others => '0');
  dbg_tt(15 downto  8) <= tt_pos;
  dbg_tt( 7 downto  0) <= std_logic_vector(tt_rd_last);
  dbg_trapcnt <= std_logic_vector(trap_cnt_r);
  dbg_vctl    <= v_ctrl;
  dbg_ia   <= p_addr(P_CPU_I);
  dbg_id   <= p_dout(P_CPU_I);
  dbg_iv   <= p_ack(P_CPU_I);
  dbg_run  <= nReset;

  -- Keep the address and data from the moment the i-cache answered
  ic_watch : process (clk)
  begin
    if rising_edge(clk) then
      -- Put the address, the data and the strobe out on the same beat; a
      -- strobe one clock early would record the previous address.
      dbg_ic_v <= ic_ack;
      if ic_ack = '1' then
        dbg_ic_a <= ic_addr;
        dbg_ic_d <= ic_dout;
      end if;
    end if;
  end process;
  with bstate select dbg_bst <=
    "000" when BS_SETTLE, "001" when BS_IDLE,  "010" when BS_WAIT_IC,
    "011" when BS_WAIT_SD, "100" when BS_FAST, "101" when BS_HOLD;
  pal_ra  <= to_integer(unsigned(addr_out(15 downto 2)))
             when unsigned(addr_out(15 downto 2)) < 4368 else 0;

  -- Work RAM, 64KB: one write port, one read port
  wram_ram : process (clk)
  begin
    if rising_edge(clk) then
      if wram_we(1) = '1' then wram(wram_wa)(15 downto 8) <= wram_wd(15 downto 8); end if;
      if wram_we(0) = '1' then wram(wram_wa)( 7 downto 0) <= wram_wd( 7 downto 0); end if;
      wram_q <= wram(wram_ra);
    end if;
  end process;

  -- A copy of the palette, with the high and low halves of the 32-bit word in
  -- separate RAMs
  pal_ram : process (clk)
  begin
    if rising_edge(clk) then
      if palhi_we(1) = '1' then palhi(pal_wa)(15 downto 8) <= pal_wd(15 downto 8); end if;
      if palhi_we(0) = '1' then palhi(pal_wa)( 7 downto 0) <= pal_wd( 7 downto 0); end if;
      if pallo_we(1) = '1' then pallo(pal_wa)(15 downto 8) <= pal_wd(15 downto 8); end if;
      if pallo_we(0) = '1' then pallo(pal_wa)( 7 downto 0) <= pal_wd( 7 downto 0); end if;
      palhi_q <= palhi(pal_ra);
      pallo_q <= pallo(pal_ra);
    end if;
  end process;

  -- Hold the CPU until the disk check finishes, and leave it held if the disk
  -- did not match. With an expected value of 0 there is no check and it starts
  -- straight away.
  nReset <= '0' when (reset = '1' or chk_done = '0' or chk_bad = '1'
                      or halt_cpu = '1') else '1';

  disk_bad <= chk_bad;
  dbg_addr <= addr_out(23 downto 0);
  dbg_err  <= err_val;
  dbg_flags <= "000" & ide_seen & hd_mounted & chk_bad & chk_done & vb_pending;

  -- CPU rate: faster only while fast_boot is set. Slowing down (cpu_slow,
  -- for diagnosis) wins over speeding up.
  cdiv_lim <= bus_lim + trim_extra
                when bus_cyc /= "000" and bus_step = '1' and fast_boot = '0'
                     and cpu_slow = "00" else
              cdiv_max + trim_extra;

  -- Registered: the multiply would not settle in one clock on top of the
  -- compare, and its inputs only change from the OSD or at fast_boot's end.
  process (clk)
  begin
    if rising_edge(clk) then
      bus_lim <= (cdiv_max + 1) * (2 + to_integer(unsigned(bus_cyc))) - 1;
    end if;
  end process;

  cdiv_max <= CPU_DIV*4-1 when cpu_slow = "10" else
              CPU_DIV*2-1 when cpu_slow = "01" else
              CPU_DIV_FAST-1 when fast_boot = '1' else
              CPU_DIV*4-1 when cpu_rate(1) = '1' else
              CPU_DIV*2-1 when cpu_rate = "01" else
              CPU_DIV-1;
  ide_read <= ide_seen;

  cpu : entity work.TG68KdotC_Kernel
    generic map (
      SR_Read => 2, VBR_Stackframe => 2, extAddr_Mode => 2,
      MUL_Mode => 2, DIV_Mode => 2, BitField => 2,
      BarrelShifter => 1, MUL_Hardware => 1
    )
    port map (
      clk => clk, nReset => nReset, clkena_in => cpu_ce_cpu,
      data_in => data_in, IPL => ipl, IPL_autovector => '1', berr => '0',
      CPU => "11",
      addr_out => addr_out, data_write => data_write,
      nWr => nWr, nUDS => nUDS, nLDS => nLDS,
      busstate => busstate, longword => open, nResetOut => open,
      FC => open, clr_berr => open, skipFetch => open,
      regin_out => open, CACR_out => open,
      D_CACHE_out => open, VBR_out => open,
      trap_int_out => trap_ack
    );

  arb : entity work.sdram_arb
    port map (
      clk => clk, reset => reset,
      p_addr => p_addr, p_req => p_req, p_we => p_we, p_long => p_long,
      p_be => p_be, p_din => p_din, p_dout => p_dout, p_ack => p_ack,
      m_addr => sd_addr, m_req => sd_req, m_we => sd_we, m_long => sd_long,
      m_be => sd_be, m_din => sd_din, m_dout => sd_dout, m_ack => sd_ack,
      busy_cnt => open, max_wait => open,
      dbg_turns => arb_turns, dbg_promo => arb_promo
    );

  ic : entity work.icache
    generic map (ADDR_W => 24, LINE_LOG => 4, IDX_LOG => 8)
    port map (
      clk => clk, reset => reset,
      bypass => no_icache,
      c_addr => ic_addr, c_req => ic_req, c_dout => ic_dout, c_ack => ic_ack,
      m_addr => icm_addr, m_req => icm_req,
      m_ack => p_ack(P_CPU_I), m_din => p_dout(P_CPU_I),
      n_hit => ic_hit, n_miss => ic_miss
    );

  p_addr(P_CPU_I) <= std_logic_vector(to_unsigned(BASE_PRG, 25) or
                                      resize(unsigned(icm_addr), 25));
  p_req(P_CPU_I)  <= icm_req;

  p_addr(P_CPU_D) <= cd_addr;
  p_req(P_CPU_D)  <= cd_req;
  p_we(P_CPU_D)   <= cd_we;
  p_long(P_CPU_D) <= cd_long;
  p_din(P_CPU_D)  <= cd_din;
  p_be(2*P_CPU_D+1 downto 2*P_CPU_D) <= cd_be;
  p_long(P_CPU_I) <= '1';

  vid : entity work.djmain_video
    generic map (V_START => V_START)
    port map (
      clk => clk, reset => reset,
      treg_addr => treg_addr, treg_din => treg_din, treg_we => treg_we,
      vram_addr => vram_addr, vram_din => vram_din, vram_dout => vram_dout,
      vram_we => vram_we, vram_be => vram_be,
      obj_addr => obj_addr, obj_din => obj_din, obj_dout => obj_dout,
      obj_we => obj_we, obj_be => obj_be,
      pal_addr => pal_addr, pal_din => pal_din, pal_we => pal_we,
      pal_be => pal_be,
      -- Sprite palette base: K055555 register 29 (SUB2 PAL). MAME maps bits
      -- 31..24 of a 32-bit word to even-numbered registers and 15..8 to odd
      -- ones (MAME konamiic.c). 29 is odd, so it is the byte at $5A003A,
      -- i.e. the high half of 16-bit word 29, not the low half of word 14.
      spr_cbase => k5regs(29)(13 downto 8),
      -- Priorities. MAME's register numbers 7 / 10 / 17 are the high bytes of
      -- our 16-bit words (bits 31..24 of a 32-bit word are the even registers,
      -- 15..8 the odd ones). A larger value is nearer the front.
      dbg_ovf   => vid_ovf,
      pri_l0    => k5regs(7)(15 downto 8),
      pri_l1    => k5regs(10)(15 downto 8),
      pri_spr   => k5regs(17)(15 downto 8),
      trom_addr => trom_addr, trom_req => trom_req, trom_ack => trom_ack,
      trom_data => p_dout(0),
      srom_addr => srom_addr, srom_req => srom_req, srom_ack => srom_ack,
      srom_data => p_dout(1),
      ce_pix => ce_pix, r => vid_r, g => vid_g, b => vid_b,
      hs => hs, vs => vs, hblank => hblank, vblank => vblank,
      vbl_irq => vbl_irq
    );

  p_addr(0) <= std_logic_vector(to_unsigned(
                 BASE_TILE + to_integer(unsigned(trom_addr)) * 4, 25));
  p_req(0)  <= trom_req and not solo_cpu;
  p_long(0) <= '1';
  trom_ack  <= p_ack(0);

  p_addr(1) <= std_logic_vector(to_unsigned(
                 BASE_SPR + to_integer(unsigned(srom_addr)) * 4, 25));
  p_req(1)  <= srom_req and not solo_cpu;
  p_long(1) <= '1';
  srom_ack  <= p_ack(1);

  -- Two sound chips. Both are written with the same values, so the CPU side
  -- does the selecting.
  gen_snd : for i in 0 to 1 generate
    u : entity work.k054539
      port map (
        clk => clk, reset => reset,
        cpu_addr => s_addr, cpu_din => s_din(i), cpu_dout => s_dout(i),
        cpu_we => s_we(i), cpu_re => s_re,
        wave_addr => w_addr(i), wave_req => w_req(i), wave_ack => w_ack(i),
        wave_data => w_data, wave_inv => wave_inv,
        sample_tick => sample_tick,
        out_l => o_l(i), out_r => o_r(i), out_valid => o_valid(i),
        dbg_koff_ch  => koff_ch(i),  dbg_koff_cnt => koff_cnt(i),
        dbg_koff_pos => koff_pos(i), dbg_koff_val => koff_val(i),
        dbg_pos0     => pos0_all(i),
        dbg_koff_ev  => kev_ev(i), dbg_koff_st => kev_st(i)
      );
    p_addr(2+i) <= std_logic_vector(to_unsigned(BASE_WAVE, 25) or
                                    resize(unsigned(w_addr(i)), 25));
    p_req(2+i)  <= w_req(i) and not solo_cpu;
    p_long(2+i) <= '1';
    w_ack(i)    <= p_ack(2+i);
  end generate;
  w_data <= p_dout(2) when w_ack(0) = '1' else p_dout(3);

  hd : entity work.ide
    generic map (BUF_SECT => 16)
    port map (
      clk => clk, reset => reset,
      a_sel => a_sel, a_alt => a_alt, a_din => a_din, a_dout => a_dout,
      a_we => a_we, a_re => a_re, irq => ide_irq,
      sec_req => sec_req, key_valid => key_valid, key => ata_key,
      d_lba => d_lba, d_req => d_req, d_data => d_data,
      d_wr => d_wr, d_done => d_done
    );

  -- IDE monitor, only for dbg_ide / dbg_v64
  dbg_v64 <= v64h_r & v64l_r;

  dbg_ide <= std_logic_vector(ide_cmd_r)
           & std_logic_vector(ide_cmdc_r)
           & std_logic_vector(ide_irqc_r)
           & std_logic_vector(ide_stat_r);

  ide_watch : process (clk)
    variable st_pend : std_logic := '0';
  begin
    if rising_edge(clk) then
      if reset = '1' then
        ide_cmd_r  <= (others => '0');
        ide_cmdc_r <= (others => '0');
        ide_irqc_r <= (others => '0');
        ide_stat_r <= (others => '0');
        st_pend    := '0';
      else
        -- a write to the command register
        if a_we = '1' and a_alt = '0' and a_sel = "111" then
          ide_cmd_r  <= a_din(7 downto 0);
          ide_cmdc_r <= ide_cmdc_r + 1;
        end if;

        -- the interrupt's rising edge
        ide_irq_d <= ide_irq;
        if ide_irq = '1' and ide_irq_d = '0' then
          ide_irqc_r <= ide_irqc_r + 1;
        end if;

        -- Reading status: the data appears the clock after the address
        if st_pend = '1' then
          ide_stat_r <= a_dout(7 downto 0);
        end if;
        st_pend := '0';
        if a_re = '1' and a_alt = '0' and a_sel = "111" then
          st_pend := '1';
        end if;
      end if;
    end if;
  end process;

  tt : entity work.turntable
    port map (
      clk => clk, reset => reset, sel => tt_sel,
      dial0 => tt0, dial1 => tt1, rd => tt_rd, pos => tt_pos
    );

  chk : entity work.disk_check
    port map (
      clk => clk, reset => reset,
      crc_exp => disk_crc_exp, mounted => hd_mounted,
      i_lba => d_lba, i_req => d_req, i_data => d_data,
      i_wr => d_wr, i_done => d_done,
      s_lba => e_lba, s_req => e_req, s_data => e_data,
      s_wr => e_wr, s_done => e_done,
      done => chk_done, bad => chk_bad, crc => dbg_crc
    );

  sdd : entity work.sd_disk
    port map (
      clk => clk, reset => reset,
      d_lba => e_lba, d_req => e_req, d_data => e_data,
      d_wr => e_wr, d_done => e_done,
      sd_lba => hd_lba, sd_rd => hd_rd, sd_ack => hd_ack,
      sd_buff_dout => hd_buff_dout, sd_buff_wr => hd_buff_wr,
      img_mounted => img_mounted, img_size => img_size, mounted => hd_mounted
    );

  -- Mixing: add the two chips and saturate to 16 bits. integer_vector is a
  -- VHDL-2008 type the synthesis tool does not accept, so a local type is
  -- declared instead.
  mixer : process (clk)
    type int2_t is array (0 to 1) of integer;
    variable sl, sr : integer;
    variable have : std_logic_vector(1 downto 0) := "00";
    variable hl, hr : int2_t := (0, 0);
  begin
    if rising_edge(clk) then
      for i in 0 to 1 loop
        if o_valid(i) = '1' then
          have(i) := '1';
          hl(i) := to_integer(signed(o_l(i)));
          hr(i) := to_integer(signed(o_r(i)));
        end if;
      end loop;
      if have = "11" then
        have := "00";
        sl := hl(0) + hl(1); sr := hr(0) + hr(1);
        if sl >  32767 then sl :=  32767; end if;
        if sl < -32768 then sl := -32768; end if;
        if sr >  32767 then sr :=  32767; end if;
        if sr < -32768 then sr := -32768; end if;
        aud_l <= std_logic_vector(to_signed(sl, 16));
        aud_r <= std_logic_vector(to_signed(sr, 16));
      end if;
    end if;
  end process;

  pause_all <= pause_cpu or pause;

  -- The 48kHz tick (96MHz / 2000). While paused it is held, so the sound cores
  -- produce nothing and the output keeps its last value.
  tick : process (clk)
    variable c : integer range 0 to 1999 := 0;
  begin
    if rising_edge(clk) then
      sample_tick <= '0';
      if pause = '0' then
        if c = 1999 then c := 0; sample_tick <= '1'; else c := c + 1; end if;
      end if;
    end if;
  end process;


  -- -------------------------------------------------------------------
  -- CPU bus
  --
  -- Decode the address, pick who answers, and hold the CPU until the answer
  -- arrives simply by not raising clkena_in. Fast targets (on-chip RAM and
  -- registers) answer in one clock; slow ones (the i-cache, the SDRAM) are
  -- waited for. Even a fast answer only lets the CPU advance once every
  -- CPU_DIV clocks.
  --
  -- -------------------------------------------------------------------
  buscyc : process (clk)
    variable a    : unsigned(23 downto 0);
    variable pidx : integer;
    variable widx : integer;
    variable swi  : integer;   -- sound register number, so the subtraction happens once

    variable rd   : std_logic_vector(15 downto 0);


    -- Pick the byte of a 32-bit word selected by the low 2 address bits. The
    -- SDRAM returns 32 bits on a 4-byte boundary, so there are four cases.
    function rdbyte(w : std_logic_vector(31 downto 0); i : integer)
      return std_logic_vector is
    begin
      case i mod 4 is
        when 0      => return w(31 downto 24);
        when 1      => return w(23 downto 16);
        when 2      => return w(15 downto  8);
        when others => return w( 7 downto  0);
      end case;
    end function;

    -- which half of the 32-bit word
    function is_hi(x : unsigned) return boolean is
    begin
      return x(1) = '0';
    end function;
  begin
    if rising_edge(clk) then
      cpu_ce   <= '0';
      cpu_ce_cpu <= '0';
      treg_we  <= '0';
      vram_we  <= '0';
      obj_we   <= '0';
      pal_we   <= '0';
      wram_we  <= "00";
      palhi_we <= "00";
      pallo_we <= "00";
      s_we     <= "00";
      s_re     <= '0';
      a_we     <= '0';
      a_re     <= '0';
      pause_q  <= pause_all;
      wave_inv <= '0';
      tt_rd    <= '0';

      if reset = '1' then
        bstate <= BS_SETTLE;
        cdiv   <= 0;
        trim_acc   <= (others => '0');
        trim_extra <= 0;
        ic_req <= '0';
        cd_req <= '0';
        v_ctrl   <= (others => '0');
        snd_bank <= (others => '0');
        err_val  <= (others => '0');
        vb_pending <= '0';
        ide_pending <= '0';
        ide_seen <= '0';
        -- start the tune measurement over
        bgm_run  <= '0';
        bgm_done <= '0';
        kon_n    <= (others => '0');
        pos47    <= (others => '0');
        pos547   <= (others => '0');
        pos1121  <= (others => '0');
        kev_n    <= (others => '0');
        spl_seen <= "000";
        work_arm  <= '0';
        work_max  <= (others => '0');
        sect_cnt  <= (others => (others => '0'));
        sect_prev <= "0000";

      else
        if cdiv < cdiv_lim then
          cdiv <= cdiv + 1;
        elsif cdiv > cdiv_lim then
          -- catch up when fast_boot changed and lowered the limit
          cdiv <= cdiv_lim;
        end if;
        a := cpu_addr(addr_out(23 downto 0), map_swap);

        for i in 0 to 1 loop
          if kev_ev(i) = '1' and kev_n < 4 then
            kev_log(to_integer(kev_n(1 downto 0))) <=
              std_logic_vector(vbl_cnt_r(15 downto 0) - bgm_on)
              & "000" & std_logic_vector(to_unsigned(i, 1))
              & koff_ch(i)
              & koff_pos(i)
              & kev_st(i);
            kev_n <= kev_n + 1;
          end if;
        end loop;
        if tt_rd = '1' then
          tt_rd_cnt <= tt_rd_cnt + 1;
        end if;
        if vbl_irq = '1' then
          vbl_cnt_r <= vbl_cnt_r + 1;
          tt_rd_last <= tt_rd_cnt;
          tt_rd_cnt  <= (others => '0');
          -- Two of the three snapshots of how far channel 0 has played, at
          -- the frames MAME was measured at (the third is taken when the tune
          -- stops). Taken on the vertical blank so the moment
          -- matches MAME's, which samples once a frame as well.
          if bgm_run = '1' then
            case to_integer(vbl_cnt_r(15 downto 0) - bgm_on) is
              when 47   => pos47   <= unsigned(pos0_all(0));
              when 547  => pos547  <= unsigned(pos0_all(0));
              when others => null;
            end case;
          end if;
        end if;
        if cpu_ce = '1' then
          cpu_tick <= cpu_tick + 1;
          -- The whole clocks come from the high 4 bits; the low 8 are added
          -- up and buy one more clock each time they carry.
          if unsigned('0' & trim_acc) + unsigned('0' & cpu_trim(7 downto 0)) > 255 then
            trim_extra <= to_integer(unsigned(cpu_trim(11 downto 8))) + 1;
          else
            trim_extra <= to_integer(unsigned(cpu_trim(11 downto 8)));
          end if;
          trim_acc <= trim_acc + unsigned(cpu_trim(7 downto 0));
        end if;
        if vid_ovf(0) = '1' then ovf_t_cnt <= ovf_t_cnt + 1; end if;
        if vid_ovf(1) = '1' then ovf_s_cnt <= ovf_s_cnt + 1; end if;
        if trap_ack = '1' and trap_prev = '0' then
          trap_cnt_r <= trap_cnt_r + 1;
        end if;
        trap_prev <= trap_ack;
        -- A pending VBlank interrupt. One that arrives while interrupts are
        -- masked (v_ctrl bit 15 clear) is raised as soon as they are enabled,
        -- and cleared once the CPU takes it. Failing to clear it re-enters the
        -- handler many times per frame. (With IPL_autovector='1' the CPU never
        -- drives FC="111", so trap_int_out from the CPU is used instead.)
        --
        -- Clear it only when IRQ4 was taken. trap_int_out only says "some
        -- interrupt was taken", so used directly it also clears the pending
        -- VBlank when the drive interrupt (IRQ1) is taken. A VBlank held
        -- through the masked period would then never be delivered when
        -- interrupts are enabled, waiting until the next frame and diverging
        -- from MAME. ipl = "011" is IRQ4, and VBlank outranks the drive, so
        -- that tells the two apart.
        --
        -- Taking IRQ4 also starts the work / idle split and the four parts
        -- of the title tune. Both are read off the instruction fetch address:
        -- ic_ack goes high on the beat the i-cache hands an instruction over,
        -- so ic_addr is then the address being executed. Prefetch means an
        -- address can be fetched without being run, so these are close
        -- figures rather than exact ones; the loop count at 0x1BD02 coming out
        -- at 1024 is what says the reading is sound.
        --
        -- The same start of frame also arms the input latency measurement.
        -- The turntable read strobe stands in for "the game read the inputs":
        -- the routine reads the buttons and the turntable together, and this
        -- strobe already exists.
        if trap_ack = '1' and trap_prev = '0' and ipl = "011" then
          vb_pending <= '0';
          irq4_cnt   <= irq4_cnt + 1;
          work_start <= cpu_tick;
          work_arm   <= '1';
          lat_arm    <= '1';
        elsif tt_rd = '1' and lat_arm = '1' then
          lat_arm  <= '0';
          lat_last <= resize(cpu_tick - work_start, 16);
          if resize(cpu_tick - work_start, 16) > lat_max then
            lat_max <= resize(cpu_tick - work_start, 16);
          end if;
        end if;
        if ic_ack = '1' then
          if unsigned(ic_addr) = 16#1BEC# and work_arm = '1' then
            work_arm  <= '0';
            work_last <= resize(cpu_tick - work_start, 16);
            if resize(cpu_tick - work_start, 16) > work_max then
              work_max <= resize(cpu_tick - work_start, 16);
            end if;
          end if;
          -- Count every pass of the four addresses and keep the frame of the
          -- first pass, rather than latching once; that makes no assumption
          -- about the order they are reached in.
          --
          -- Gated on bgm_run: before the tune starts, something reads the
          -- whole of ROM once and would otherwise set all three at once.
          if bgm_run = '1' then
            if unsigned(ic_addr) = 16#1BC14# and spl_seen(0) = '0' then
              spl_seen(0) <= '1';
              spl_l1 <= vbl_cnt_r(15 downto 0) - bgm_on;
            end if;
            if unsigned(ic_addr) = 16#1BD02# and spl_seen(1) = '0' then
              spl_seen(1) <= '1';
              spl_l0 <= vbl_cnt_r(15 downto 0) - bgm_on;
            end if;
            if unsigned(ic_addr) = 16#1BD34# and spl_seen(2) = '0' then
              spl_seen(2) <= '1';
              spl_l2 <= vbl_cnt_r(15 downto 0) - bgm_on;
            end if;
          end if;
          for i in 0 to 3 loop
            if (i = 0 and unsigned(ic_addr) = 16#1BC14#) or
               (i = 1 and unsigned(ic_addr) = 16#1BD34#) or
               (i = 2 and unsigned(ic_addr) = 16#1BD02#) or
               (i = 3 and unsigned(ic_addr) = 16#1BD90#) then
              -- The same address is read more than once while the instruction
              -- is being put together, so only count coming back to it.
              if sect_prev(i) = '0' and sect_cnt(i) /= x"FFFF" then
                sect_cnt(i) <= sect_cnt(i) + 1;
                if sect_cnt(i) = 0 then
                  if i = 0 then sect_f1 <= vbl_cnt_r(15 downto 0); end if;
                  if i = 3 then sect_f4 <= vbl_cnt_r(15 downto 0); end if;
                end if;
              end if;
              sect_prev(i) <= '1';
            else
              sect_prev(i) <= '0';
            end if;
          end loop;
        end if;
        if vbl_irq = '1' then vb_pending <= '1'; end if;

        -- The drive interrupt works the same way: remembered on its rising
        -- edge, cleared when the CPU takes it, and also cleared when the drive
        -- itself drops it (MAME's CLEAR_LINE).
        ide_irq_q <= ide_irq;
        if ide_irq = '1' and ide_irq_q = '0' then ide_pending <= '1'; end if;
        if ide_irq = '0' then ide_pending <= '0'; end if;
        if trap_ack = '1' and trap_prev = '0' and ipl = "110" then
          ide_pending <= '0';
        end if;

        case bstate is

          -- ---------------------------------------------------------
          when BS_SETTLE =>
            bstate <= BS_IDLE;

          -- ---------------------------------------------------------
          when BS_IDLE =>
            if busstate = "01" then
              bus_step <= '0';
            else
              bus_step <= '1';
            end if;
            if busstate = "00" then
              fetch_step <= '1';
            else
              fetch_step <= '0';
            end if;
            if busstate = "01" then
              -- internal work that does not touch the bus
              bstate <= BS_FAST;
              fastq  <= 1;

            elsif nWr = '1' and a < x"400000" then
              -- program ROM read, through the instruction cache
              ic_addr <= std_logic_vector(a);
              if a >= x"100000" then
                ic_addr(23 downto 16) <= std_logic_vector(a(23 downto 16) + PRGX_OFS);
              end if;
              ic_req  <= '1';
              bstate  <= BS_WAIT_IC;

            elsif a >= x"500000" and a <= x"57FFFF" then
              -- the wave RAM window; one bank is 512KB
              cd_addr <= cand_wave;
              cd_we   <= not nWr;
              cd_long <= '0';
              cd_din  <= data_write;
              cd_be(1) <= not nUDS;
              cd_be(0) <= not nLDS;
              cd_req  <= '1';
              if nWr = '0' then wave_inv <= '1'; end if;
              bstate <= BS_WAIT_SD;

            elsif nWr = '1' and a >= x"600000" and a <= x"601FFF" then
              -- Tile ROM read-through, used by the POST. As in MAME's
              -- v_rom_r: one 32-bit word maps to two ROM bytes, and a value is
              -- only returned for the high word (the low word reads 0).
              --
              -- This has to be a 32-bit read on a 4-byte boundary. With a
              -- 16-bit read the SDRAM only updates the high 16 bits, so asking
              -- for the low two bytes picks up leftovers from the last read.
              cd_addr <= cand_tile;
              cd_we   <= '0';
              cd_long <= '1';
              cd_req  <= '1';
              ridx_s <= tbyi;
              bstate <= BS_WAIT_SD;

            elsif nWr = '1' and a >= x"803800" and a <= x"803FFF" then
              -- sprite ROM read-through, used by the POST
              cd_addr <= cand_spr;
              cd_we   <= '0';
              cd_long <= '1';
              cd_req  <= '1';
              ridx_s <= sbyi;
              bstate <= BS_WAIT_SD;

            else
              -- targets that live inside the FPGA
              if nWr = '0' then
                ------------------------------------------------ writes
                if a >= x"400000" and a <= x"40FFFF" then
                  wram_wa <= to_integer(a(15 downto 1));
                  wram_wd <= data_write;
                  wram_we <= (not nUDS) & (not nLDS);

                elsif a >= x"480000" and a <= x"48443F" then
                  -- Write only the changed byte instead of
                  -- read-modify-write, and pass the same byte enables to the
                  -- display-side palette. A colour is 00 BB GG RR within the
                  -- 32-bit word: BB is the low byte of the high word, GG and
                  -- RR are the low word.
                  pidx := to_integer(a(15 downto 2));
                  pal_wa  <= pidx;
                  pal_wd  <= data_write;
                  if is_hi(a) then
                    palhi_we <= (not nUDS) & (not nLDS);
                    pal_be   <= (not nLDS) & "00";
                    pal_din  <= data_write(7 downto 0) & x"0000";
                  else
                    pallo_we <= (not nUDS) & (not nLDS);
                    pal_be   <= '0' & (not nUDS) & (not nLDS);
                    pal_din  <= x"00" & data_write;
                  end if;
                  pal_addr <= std_logic_vector(to_unsigned(pidx, 13));
                  pal_we   <= '1';

                elsif a >= x"580000" and a <= x"58003F" then
                  widx := to_integer(a - x"580000") / 2;
                  -- Byte writes exist, so merge with the stored value first
                  rd := tregs(widx);
                  if nUDS = '0' then rd(15 downto 8) := data_write(15 downto 8); end if;
                  if nLDS = '0' then rd( 7 downto 0) := data_write( 7 downto 0); end if;
                  tregs(widx) <= rd;
                  treg_addr <= std_logic_vector(to_unsigned(widx, 5));
                  treg_din  <= rd;
                  treg_we   <= '1';

                elsif a >= x"5A0000" and a <= x"5A005F" then
                  widx := to_integer(a - x"5A0000") / 2;
                  rd := k5regs(widx);
                  if nUDS = '0' then rd(15 downto 8) := data_write(15 downto 8); end if;
                  if nLDS = '0' then rd( 7 downto 0) := data_write( 7 downto 0); end if;
                  k5regs(widx) <= rd;

                elsif a >= x"5B0000" and a <= x"5B04FF" then
                  -- Do the address subtraction and halving once; repeating
                  -- the expression builds that many subtractors.
                  swi := to_integer(a - x"5B0000") / 2;
                  s_addr <= std_logic_vector(to_unsigned(swi, 10));
                  s_din(0) <= data_write(15 downto 8);
                  s_din(1) <= data_write( 7 downto 0);
                  if nUDS = '0' then s_we(0) <= '1'; end if;
                  if nLDS = '0' then s_we(1) <= '1'; end if;
                  -- Log key-ons and key-offs while the tune plays. This sits
                  -- outside the start/stop decision below, so the write that
                  -- ends the tune is in the log as well.
                  if nUDS = '0' and (swi = 16#214# or swi = 16#215#)
                     and bgm_run = '1' and kon_n < 16 then
                    kon_log(to_integer(kon_n)) <=
                      std_logic_vector(vbl_cnt_r(15 downto 0) - bgm_on)
                      & std_logic_vector(to_unsigned(swi mod 256, 8))
                      & data_write(15 downto 8);
                    kon_n <= kon_n + 1;
                  end if;
                  -- Remember where the music starts and stops (chip 0 only)
                  if nUDS = '0' and swi = 16#214#
                     and data_write(15 downto 8) /= x"00"
                     and bgm_run = '0' and bgm_done = '0' then
                    bgm_on  <= vbl_cnt_r(15 downto 0);
                    irq4_on <= irq4_cnt;
                    cpu_on  <= cpu_tick;
                    bgm_run <= '1';
                  elsif nUDS = '0' and swi = 16#215#
                     and data_write(15 downto 8) = x"FF"
                     and bgm_run = '1' then
                    bgm_off  <= vbl_cnt_r(15 downto 0);
                    -- Take the third snapshot here rather than on a frame
                    -- number: this is the write that stops the tune, so it is
                    -- exactly the moment MAME's 0x71FCE0 was measured at.
                    -- Latching on the frame count would miss it: the count is
                    -- one behind at the vertical blank that starts the frame.
                    pos1121  <= unsigned(pos0_all(0));
                    irq4_off <= irq4_cnt;
                    cpu_off  <= cpu_tick;
                    bgm_run  <= '0';
                    bgm_done <= '1';
                  end if;

                elsif a >= x"5D4000" and a <= x"5D4003" then
                  if is_hi(a) then v_ctrl <= data_write; end if;

                elsif a >= x"5D6000" and a <= x"5D6003" then
                  if is_hi(a) then snd_bank <= data_write(4 downto 0); end if;
                  err_val <= data_write;

                elsif a >= x"5E0000" and a <= x"5E0003" then
                  -- Which turntable to read comes from bit 3 of 0x5E0001.
                  -- MAME looks at bit 19 of the 32-bit word, which is that
                  -- same bit.
                  if is_hi(a) and nLDS = '0' then tt_sel <= data_write(3); end if;

                elsif a >= x"801000" and a <= x"8017FF" then
                  widx := to_integer(a - x"801000") / 2;
                  obj_addr <= std_logic_vector(to_unsigned(widx, 10));
                  obj_din  <= data_write;
                  obj_be(1) <= not nUDS;
                  obj_be(0) <= not nLDS;
                  obj_we   <= '1';

                elsif a >= x"803000" and a <= x"80309F" then
                  widx := to_integer(a - x"803000") / 2;
                  rd := oregs(widx);
                  if nUDS = '0' then rd(15 downto 8) := data_write(15 downto 8); end if;
                  if nLDS = '0' then rd( 7 downto 0) := data_write( 7 downto 0); end if;
                  oregs(widx) <= rd;

                elsif a >= x"C00000" and a <= x"C01FFF" then
                  widx := to_integer(a - x"C00000") / 2;
                  vram_addr <= std_logic_vector(to_unsigned(widx, 12));
                  vram_din  <= data_write;
                  vram_be(1) <= not nUDS;
                  vram_be(0) <= not nLDS;
                  vram_we   <= '1';

                elsif a >= x"F00000" and a <= x"F0000F" then
                  -- IDE. One 32-bit word holds two 8-bit registers, and which
                  -- one is addressed comes from a(1) -- which half of the
                  -- 32-bit word -- not from the byte lanes (nUDS/nLDS).
                  --   a(1)='0' ... even side = 2*offset   (SECCNT / LBA1 / DEV+HEAD)
                  --   a(1)='1' ... odd side  = 2*offset+1 (FEATURE / LBA0 / LBA2 / COMMAND)
                  -- Selecting on nUDS/nLDS would send move.w #$ef,$f0000e to
                  -- DEV+HEAD instead of COMMAND. This mapping was measured in
                  -- MAME.
                  a_alt <= '0';
                  a_din <= data_write;
                  a_sel <= std_logic_vector(a(3 downto 1));
                  a_we <= '1';

                elsif a >= x"F4000C" and a <= x"F4000F" then
                  a_alt <= '1';
                  a_din <= x"00" & data_write(15 downto 8);
                  a_we  <= '1';
                end if;
              else
                ------------------------------------------------ issuing reads early
                -- Block RAM returns data one clock after the address. Without
                -- driving the address here, what BS_FAST reads is whatever was
                -- last written, and the POST's VRAM test fails.
                if a >= x"C00000" and a <= x"C01FFF" then
                  vram_addr <= std_logic_vector(to_unsigned(
                                 to_integer(a - x"C00000") / 2, 12));
                elsif a >= x"801000" and a <= x"8017FF" then
                  obj_addr <= std_logic_vector(to_unsigned(
                                to_integer(a - x"801000") / 2, 10));
                elsif a >= x"5B0000" and a <= x"5B04FF" then
                  s_addr <= std_logic_vector(to_unsigned(
                              to_integer(a - x"5B0000") / 2, 10));
                  s_re <= '1';
                elsif a >= x"F00000" and a <= x"F0000F" then
                  -- Reads work like writes: a(1) selects the even or odd
                  -- register. Offset 0 is the data register, though, and
                  -- returns one 16-bit word from either half of the word.
                  if a(3 downto 2) = "00" then
                    a_sel <= "000";
                  else
                    a_sel <= std_logic_vector(a(3 downto 1));
                  end if;
                  a_alt <= '0';
                  a_re  <= '1';
                  if a < x"F00004" then ide_seen <= '1'; end if;
                elsif a >= x"F4000C" and a <= x"F4000F" then
                  a_alt <= '1';
                  a_re  <= '1';
                elsif a >= x"5E0000" and a <= x"5E0003" and not is_hi(a) then
                  -- Each turntable read advances its accumulator. The value
                  -- is used in BS_FAST, so strobing here is early enough.
                  tt_rd <= '1';
                end if;
              end if;

              bstate <= BS_FAST;
              fastq  <= 0;
            end if;

          -- ---------------------------------------------------------
          when BS_FAST =>
            -- one clock is enough for the on-chip RAM value to settle
            if fastq = 0 then
              fastq <= 1;
            else
              rd := (others => '0');
              if a >= x"400000" and a <= x"40FFFF" then
                rd := wram_fix;
              elsif a >= x"480000" and a <= x"48443F" then
                if is_hi(a) then rd := palhi_q; else rd := pallo_q; end if;
              elsif a >= x"580000" and a <= x"58003F" then
                rd := tregs(to_integer(a - x"580000") / 2);
              elsif a >= x"5B0000" and a <= x"5B04FF" then
                rd := s_dout(0) & s_dout(1);
              elsif a >= x"5C0000" and a <= x"5C0003" then
                if is_hi(a) then rd := inp5 & inp2; else rd := inp1 & inp0; end if;
              elsif a >= x"5C8000" and a <= x"5C8003" then
                if is_hi(a) then rd := inp3 & inp4; else rd := x"FFFF"; end if;
              elsif a >= x"5E0000" and a <= x"5E0003" then
                if is_hi(a) then rd := x"0000";
                else
                  rd := tt_pos & x"00";
                end if;
              elsif a >= x"801000" and a <= x"8017FF" then
                rd := obj_dout;
              elsif a >= x"803000" and a <= x"80309F" then
                rd := oregs(to_integer(a - x"803000") / 2);
              elsif a >= x"C00000" and a <= x"C01FFF" then
                rd := vram_dout;
              elsif (a >= x"F00000" and a <= x"F0000F") or
                    (a >= x"F4000C" and a <= x"F4000F") then
                if a < x"F00004" then
                  rd := a_dout;                     -- the data register is 16-bit
                elsif a >= x"F4000C" then
                  rd := a_dout(7 downto 0) & x"00"; -- alt status sits in the high byte
                elsif is_hi(a) then
                  rd := a_dout(7 downto 0) & x"00";
                else
                  rd := x"00" & a_dout(7 downto 0);
                end if;
              end if;
              -- do not capture while halted; the values mean nothing
              if pause_all = '0' and pause_q = '0' then
                data_in <= rd;
              end if;
              if cdiv >= cdiv_lim and pause_all = '0' and pause_q = '0' then
                cpu_ce <= '1';
                cpu_ce_cpu <= '1';
                cdiv   <= 0;
                bstate <= BS_SETTLE;
              end if;
            end if;

          -- ---------------------------------------------------------
          when BS_WAIT_IC =>
            if ic_ack = '1' then
              ic_req  <= '0';
              -- the memory test: movem.l D0-D2/A0-A2,-(A7) -> moveq #0,D7 / rts
              if fast_boot = '1' and fetch_step = '1' and unsigned(post_skip) /= 0
                 and ic_addr = post_skip and ic_dout = x"48E7" then
                data_in <= x"7E00";
              elsif fast_boot = '1' and fetch_step = '1' and unsigned(post_skip) /= 0
                 and unsigned(ic_addr) = unsigned(post_skip) + 2 and ic_dout = x"E0E0" then
                data_in <= x"4E75";
              else
                data_in <= ic_dout;
              end if;
              -- watch the read of vector 28
              if unsigned(ic_addr) = 16#70# then
                v70h_r <= ic_dout;
                n70_r  <= n70_r + 1;
              elsif unsigned(ic_addr) = 16#72# then
                v70l_r <= ic_dout;
              -- watch vector 25 as well; it is the drive interrupt
              elsif unsigned(ic_addr) = 16#64# then
                v64h_r <= ic_dout;
              elsif unsigned(ic_addr) = 16#66# then
                v64l_r <= ic_dout;
              end if;
              if cdiv >= cdiv_lim and pause_all = '0' and pause_q = '0' then
                cpu_ce <= '1';
                cpu_ce_cpu <= '1';
                cdiv   <= 0;
                bstate <= BS_SETTLE;
              else
                bstate <= BS_HOLD;
              end if;
            end if;

          -- ---------------------------------------------------------
          when BS_WAIT_SD =>
            if p_ack(P_CPU_D) = '1' then
              cd_req <= '0';
              if a >= x"500000" and a <= x"57FFFF" then
                data_in <= p_dout(P_CPU_D)(31 downto 16);
              elsif a >= x"600000" and a <= x"601FFF" and not is_hi(a) then
                -- Read-through returns one byte duplicated into two lanes;
                -- the low word reads 0.
                data_in <= (others => '0');
              else
                data_in <= rdbyte(p_dout(P_CPU_D), ridx_s)
                         & rdbyte(p_dout(P_CPU_D), ridx_s);
              end if;
              if cdiv >= cdiv_lim and pause_all = '0' and pause_q = '0' then
                cpu_ce <= '1';
                cpu_ce_cpu <= '1';
                cdiv   <= 0;
                bstate <= BS_SETTLE;
              else
                bstate <= BS_HOLD;
              end if;
            end if;

          -- ---------------------------------------------------------
          when BS_HOLD =>
            -- The data is already in data_in; this only waits out the CPU tick
            if cdiv >= cdiv_lim and pause_all = '0' and pause_q = '0' then
              cpu_ce <= '1';
              cpu_ce_cpu <= '1';
              cdiv   <= 0;
              bstate <= BS_SETTLE;
            end if;

        end case;
      end if;
    end if;
  end process;

  -- Interrupts: VBlank is IRQ4 and the drive is IRQ1 (TG68K's IPL is active low)
  ipl <= "011" when (vb_pending = '1' and v_ctrl(15) = '1') else
         "110" when ide_pending = '1' else
         "111";

end architecture;
