-- ---------------------------------------------------------------------------
-- Konami K054539  8-channel PCM sound
--
-- Implemented from MAME's k054539.c as the specification, narrowed to what
-- DJMain (beatmania) actually uses. Measured during real play of bm2ndmix:
--   ch0/ch1 = 16-bit PCM (music), ch3 = 8-bit PCM (key sounds), no 4-bit DPCM
--
-- 4-bit DPCM is implemented (step table, saturation) as in MAME 0.289. 2nd MIX
-- plays its coin sound with it.
--
-- Reverb, as MAME 0.289 behaves. The cabinet's Effect button makes the game
-- lower the reverb send (register 0x04) of the music channels from 0xFF.
--   - A 0x2000-word buffer of signed 16-bit values (16KB of block RAM) and a
--     position rp that advances by one per output sample, wrapping at 0x2000.
--   - Each output sample reads buf[rp] and empties it. The word goes into the
--     next output sample, to both L and R, before the 16-bit clamp; added to
--     the same sample instead, the reverb lands one sample early against the
--     dry sound compared with MAME.
--   - Each sounding channel adds trunc(sample * voltab[bval] / 2), with
--     bval = min(vol + reg 0x04, 255), to slot
--     ((reg 0x06/0x07 >> 3) + 2 * rp) & 0x1FFF. rp is counted twice, so the
--     delay sweeps with rp rather than staying at the register value.
--   - With the send at 0xFF, bval saturates at 255 and the term is zero.
--
-- Against MAME 0.289 output for the same register writes and wave RAM:
-- correlation 0.998 (L) / 0.981 (R) over six seconds, 0.995-0.9996 per note on
-- the 8-bit key sounds. The residual is +/-1 sample of timing quantisation from
-- the granularity of MAME's stream updates. The reverb term itself equals
-- MAME's to within one LSB: MAME sums the dry path in double precision and
-- truncates toward zero, so the sum lands one off when the reverb word moves
-- it across zero.
--
-- Output is produced by walking the 8 channels in turn once per sample and
-- accumulating. At 48kHz there are about 2000 clocks per sample (96MHz), so a
-- single shared datapath is plenty.
-- ---------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.k054539_tables.all;

entity k054539 is
  generic (
    -- Initial reverb buffer position (power-on value only; reset leaves the
    -- position running, as MAME sets it once at start-up).
    REVERB_POS0 : natural := 0
  );
  port (
    clk        : in  std_logic;
    reset      : in  std_logic;                       -- synchronous reset, active high

    -- CPU interface, 8-bit, registers 0x000-0x22F
    cpu_addr   : in  std_logic_vector(9 downto 0);
    cpu_din    : in  std_logic_vector(7 downto 0);
    cpu_dout   : out std_logic_vector(7 downto 0);
    cpu_we     : in  std_logic;
    cpu_re     : in  std_logic;

    -- Wave memory: read from the external SDRAM 32 bits at a time, on 4-byte
    -- boundaries
    wave_addr  : out std_logic_vector(23 downto 0);
    wave_req   : out std_logic;
    wave_ack   : in  std_logic;
    wave_data  : in  std_logic_vector(31 downto 0);
    -- Pulse for one clock when the CPU writes wave RAM, to drop what was
    -- prefetched
    wave_inv   : in  std_logic := '0';

    -- request for an output sample (the 48kHz tick)
    sample_tick: in  std_logic;
    out_l      : out std_logic_vector(15 downto 0);
    out_r      : out std_logic_vector(15 downto 0);
    out_valid  : out std_logic;

    -- Debug: the last channel to hit the end marker and key itself off, the
    -- number of such key-offs, the wave address and the sample read there.
    -- The game stops a tune when it sees its channel finish, so this shows
    -- where a tune ended (0x73129A for the 2nd MIX title tune in MAME).
    -- A count of zero means no channel ever finished on its own.
    dbg_koff_ch  : out std_logic_vector(3 downto 0);
    dbg_koff_cnt : out std_logic_vector(7 downto 0);
    dbg_koff_pos : out std_logic_vector(23 downto 0);
    dbg_koff_val : out std_logic_vector(15 downto 0);
    -- Debug: wave position of channel 0. The 2nd MIX title tune is a single
    -- stereo pair on channels 0 and 1, so this shows how far it has played.
    dbg_pos0     : out std_logic_vector(23 downto 0);
    -- Debug: high for one clock each time a channel stops itself on the end
    -- marker. dbg_koff_st is that channel's loop address: the start address at
    -- 0x0C-0x0E is overwritten with the current position, so the loop address
    -- is what still identifies the sample.
    dbg_koff_ev  : out std_logic := '0';
    dbg_koff_st  : out std_logic_vector(23 downto 0)
  );
end entity;

architecture rtl of k054539 is

  -- register file 0x000-0x22F
  type regfile_t is array (0 to 559) of std_logic_vector(7 downto 0);
  signal regs : regfile_t := (others => (others => '0'));

  -- per-channel playback state
  type pos_arr   is array (0 to 7) of unsigned(23 downto 0);
  type frac_arr  is array (0 to 7) of signed(31 downto 0);
  type val_arr   is array (0 to 7) of signed(15 downto 0);
  signal ch_pos  : pos_arr  := (others => (others => '0'));
  signal ch_frac : frac_arr := (others => (others => '0'));
  signal ch_val  : val_arr  := (others => (others => '0'));
  signal ch_pval : val_arr  := (others => (others => '0'));
  -- Nibble position for 4-bit DPCM: 0 = low nibble of the byte, 1 = high
  signal ch_nib  : std_logic_vector(7 downto 0) := (others => '0');

  -- Step table for 4-bit DPCM: powers of two, times 256 (MAME 0.289).
  -- Older MAME versions have squares here (0,1,4,9,16,25,36,49).
  type dpcm_arr is array (0 to 15) of signed(15 downto 0);
  constant DPCM_TBL : dpcm_arr := (
    to_signed(     0, 16), to_signed(   256, 16), to_signed(   512, 16),
    to_signed(  1024, 16), to_signed(  2048, 16), to_signed(  4096, 16),
    to_signed(  8192, 16), to_signed( 16384, 16), to_signed(-32768, 16),
    to_signed(-16384, 16), to_signed( -8192, 16), to_signed( -4096, 16),
    to_signed( -2048, 16), to_signed( -1024, 16), to_signed(  -512, 16),
    to_signed(  -256, 16));

  type state_t is (
    ST_IDLE, ST_CH_BEGIN, ST_LOAD, ST_MIX_PREP,
    ST_ADVANCE, ST_FETCH_LO, ST_FETCH_HI, ST_EVAL,
    ST_ACCUM, ST_WRITEBACK, ST_NEXT_CH, ST_OUTPUT,
    ST_RV_RD, ST_RV_INIT, ST_RV_ADDR, ST_RV_LOOK, ST_RV_MUL1, ST_RV_MUL2,
    ST_RV_SUM, ST_RV_WRITE
  );
  signal state : state_t := ST_IDLE;
  -- The state as a number, for observation in simulation
  signal state_dbg : std_logic_vector(4 downto 0) := (others => '0');
  signal ch_dbg    : std_logic_vector(2 downto 0) := (others => '0');

  signal ch      : integer range 0 to 7 := 0;
  signal acc_l   : signed(23 downto 0) := (others => '0');
  signal acc_r   : signed(23 downto 0) := (others => '0');

  -- working registers for the current channel
  signal delta_v : signed(31 downto 0) := (others => '0');   -- pitch, signed
  signal pdelta  : signed(2 downto 0)  := (others => '0');   -- position step, +/-1 or +/-2
  signal fdelta  : signed(31 downto 0) := (others => '0');   -- fraction fixup, -/+0x10000
  signal cur_pos : unsigned(23 downto 0) := (others => '0');
  signal koff_st : unsigned(23 downto 0) := (others => '0');
  signal koff_ev : std_logic := '0';
  signal cur_frc : signed(31 downto 0) := (others => '0');
  signal cur_val : signed(15 downto 0) := (others => '0');
  signal cur_pvl : signed(15 downto 0) := (others => '0');
  signal lvol    : unsigned(15 downto 0) := (others => '0');
  signal rvol    : unsigned(15 downto 0) := (others => '0');
  -- latched whenever a channel keys itself off
  signal koff_pos : unsigned(23 downto 0) := (others => '0');
  signal koff_val : std_logic_vector(15 downto 0) := (others => '0');
  signal koff_ch  : unsigned(3 downto 0) := (others => '0');
  signal koff_cnt : unsigned(7 downto 0) := (others => '0');

  -- The volume and pan tables, looked up one state early. Doing the lookup and
  -- the multiply in the same clock is 6 levels of logic and 10.228ns, which
  -- does not fit in one 96MHz clock (10.417ns). ST_CH_BEGIN has the room, so
  -- the lookups happen there and ST_LOAD is left with the multiply alone. No
  -- state is added, so the sample timing does not depend on this split.
  signal vol_q   : unsigned(15 downto 0) := (others => '0');
  signal panl_q  : unsigned(15 downto 0) := (others => '0');
  signal panr_q  : unsigned(15 downto 0) := (others => '0');
  signal smp_lo  : std_logic_vector(7 downto 0) := (others => '0');
  signal is16    : std_logic := '0';
  -- 4-bit DPCM: two samples per byte, each a step from the previous value.
  -- Played as 8-bit PCM it comes out at double speed.
  signal isdpcm  : std_logic := '0';
  signal cur_nib : std_logic := '0';
  -- Look the step up one clock early. Extracting the nibble, selecting one of
  -- 16, adding and saturating does not fit in a single clock at 96MHz.
  signal dpcm_d  : signed(15 downto 0) := (others => '0');
  signal do_loop : std_logic := '0';
  signal retried : std_logic := '0';   -- re-evaluate after a loop only once

  -- --------------------------------------------------------------------
  -- Reverb. The buffer is block RAM with one write and one registered read
  -- port; read data is valid two states after the address is set.
  -- --------------------------------------------------------------------
  type rv_ram_t   is array (0 to 8191) of std_logic_vector(15 downto 0);
  signal rv_ram    : rv_ram_t  := (others => (others => '0'));
  signal rv_raddr  : unsigned(12 downto 0) := (others => '0');
  signal rv_rdata  : std_logic_vector(15 downto 0) := (others => '0');
  signal rv_we     : std_logic := '0';
  signal rv_waddr  : unsigned(12 downto 0) := (others => '0');
  signal rv_wdata  : std_logic_vector(15 downto 0) := (others => '0');

  signal rv_prev   : std_logic_vector(15 downto 0) := (others => '0');
  signal rv_pos    : unsigned(12 downto 0) := to_unsigned(REVERB_POS0, 13);
  signal rv_del    : unsigned(12 downto 0) := (others => '0');
  signal rv_slot   : unsigned(12 downto 0) := (others => '0');
  signal rv_bval   : unsigned(7 downto 0) := (others => '0');
  signal rv_q      : std_logic_vector(35 downto 0) := (others => '0');
  signal rv_mag    : unsigned(15 downto 0) := (others => '0');
  signal rv_neg    : std_logic := '0';
  signal rv_p1     : unsigned(33 downto 0) := (others => '0');
  signal rv_p2     : unsigned(33 downto 0) := (others => '0');
  signal rv_w      : signed(15 downto 0) := (others => '0');

  signal w_addr  : unsigned(23 downto 0) := (others => '0');
  signal w_req   : std_logic := '0';
  -- the single-byte read reply, as the state machine sees it
  signal b_ack   : std_logic := '0';
  signal b_data  : std_logic_vector(7 downto 0) := (others => '0');

  -- --------------------------------------------------------------------
  -- Prefetch buffer
  --
  -- The state machine walks the 8 channels in turn, reading one byte each.
  -- Passed straight to SDRAM, every channel reads somewhere else, so the row
  -- changes on every access; measured SDRAM occupancy went over 90% and video
  -- could no longer keep up. Holding 8 bytes per channel cuts the request
  -- count to roughly a quarter. 8 bytes is two 32-bit reads, and the RAM is
  -- 8 channels x 8 bytes = 64 bytes.
  -- --------------------------------------------------------------------
  type pf_data_t is array (0 to 7) of std_logic_vector(63 downto 0);
  type pf_tag_t  is array (0 to 7) of std_logic_vector(20 downto 0);
  signal pf_data : pf_data_t;
  signal pf_tag  : pf_tag_t;
  signal pf_val  : std_logic_vector(7 downto 0) := (others => '0');

  type pf_state_t is (PF_IDLE, PF_RD0, PF_RD1, PF_DONE);

  -- VHDL-93 cannot read an out port (Quartus rejects it), so keep an internal
  -- copy and drive the port from it.
  signal wave_req_i : std_logic := '0';
  signal pf_state : pf_state_t := PF_IDLE;

  -- Position registers (0x0C-0x0E) latched until key-on; 3 bytes per channel
  type poslatch_t is array (0 to 23) of std_logic_vector(7 downto 0);
  signal pos_latch : poslatch_t := (others => (others => '0'));

  -- Pending key-on position loads. Copying all 8 channels on one clock means
  -- 24 variable-address writes into the register array at once, which does not
  -- make timing at 96MHz. They are remembered here and retired one channel per
  -- clock instead; with ~2000 clocks per sample, being 8 clocks late is fine.
  signal keyon_req : std_logic_vector(7 downto 0) := (others => '0');

  -- Sample ticks that arrived while a sample was still being worked out. One
  -- pass can take longer than the time between ticks when the video ports hold
  -- the SDRAM, and a lost tick would leave every channel one sample behind the
  -- picture for good. They are made up as soon as the engine is free, for a
  -- stall of up to TICK_MAX ticks. The made-up samples come in a burst, of which
  -- the output keeps the last: a short skip, with the play positions right again.
  constant TICK_MAX  : integer := 63;
  signal tick_pend : integer range 0 to TICK_MAX := 0;

  -- register address helpers
  function ch_base(c : integer) return integer is
  begin
    return c * 16#20#;
  end function;

  function typ_base(c : integer) return integer is
  begin
    return 16#200# + c * 2;
  end function;

  -- The register array type brings an implicit "&" into scope, so
  -- concatenation is spelled out as a function instead.
  function cat24(hi, mid, lo : std_logic_vector(7 downto 0)) return unsigned is
    variable r : unsigned(23 downto 0);
  begin
    r(23 downto 16) := unsigned(hi);
    r(15 downto  8) := unsigned(mid);
    r( 7 downto  0) := unsigned(lo);
    return r;
  end function;

  function cat16(hi, lo : std_logic_vector(7 downto 0)) return signed is
    variable r : signed(15 downto 0);
  begin
    r(15 downto 8) := signed(hi);
    r( 7 downto 0) := signed(lo);
    return r;
  end function;

  -- widen an 8-bit sample to 16 bits by putting it in the high byte
  function samp8(b : std_logic_vector(7 downto 0)) return signed is
  begin
    return cat16(b, x"00");
  end function;

  -- volume maths shared by 8- and 16-bit paths: Q1.15 x Q1.15 -> Q1.15
  function mulq15(a : unsigned(15 downto 0); b : unsigned(15 downto 0))
    return unsigned is
    variable p : unsigned(31 downto 0);
  begin
    p := a * b;
    return p(30 downto 15);
  end function;

begin

  wave_req <= wave_req_i;


  process (clk)
    variable idx     : integer;
    variable base    : integer;
    variable tb      : integer;
    variable sum     : signed(16 downto 0);
    variable pan_raw : integer;
    variable pan_i   : integer;
    variable vol_i   : integer;
    variable prod    : signed(31 downto 0);
    variable regpos  : unsigned(23 downto 0);
    variable latch_on : boolean;
    variable c        : integer;
    variable o        : integer;
    variable regupd   : boolean;
    variable kidx     : integer range 0 to 8;
    variable step     : signed(2 downto 0);      -- how far the address advances
    variable npos     : unsigned(23 downto 0);   -- the address after advancing
    variable bsum     : unsigned(8 downto 0);
    variable absv     : signed(16 downto 0);
    variable mag      : unsigned(34 downto 0);
  begin
    if rising_edge(clk) then
      koff_ev <= '0';   -- one clock only
      out_valid <= '0';
      rv_we <= '0';

      if reset = '1' then
        state   <= ST_IDLE;
        regs    <= (others => (others => '0'));
        ch_pos  <= (others => (others => '0'));
        ch_frac <= (others => (others => '0'));
        ch_val  <= (others => (others => '0'));
        ch_pval <= (others => (others => '0'));
        ch_nib  <= (others => '0');
        keyon_req <= (others => '0');
        tick_pend <= 0;
        w_req   <= '0';
        out_l   <= (others => '0');
        out_r   <= (others => '0');

      else
        -- -------------------------------------------------------------
        -- Register writes from the CPU
        --   0x214 = key on, 0x215 = key off. Both act on the "sounding" flags
        --   in 0x22C (MAME's K054539_keyon / keyoff).
        -- -------------------------------------------------------------
        latch_on := (regs(16#22F#)(0) = '1');
        regupd   := (regs(16#22F#)(7) = '0');

        if cpu_we = '1' then
          idx := to_integer(unsigned(cpu_addr));

          if latch_on and idx < 16#100# and (idx mod 16#20#) >= 16#0C#
                                        and (idx mod 16#20#) <= 16#0E# then
            -- The three position bytes are only stashed as they are written.
            -- In "load on key-on" mode MAME keeps writes to these three out of
            -- the registers, in a side buffer, and moves them across when
            -- 0x214 arrives. Moving them at the write of 0x0E instead makes a
            -- key-on without a position rewrite resume from where the previous
            -- sound left off, hit the end immediately and go silent.
            c := idx / 16#20#;
            o := (idx mod 16#20#) - 16#0C#;
            pos_latch(c*3 + o) <= cpu_din;

          elsif idx = 16#214# then
            if latch_on then
              -- only queue the move of the stashed position; it happens below
              keyon_req <= keyon_req or cpu_din;
            end if;
            if regupd then
              regs(16#22C#) <= regs(16#22C#) or cpu_din;
            end if;

          elsif idx = 16#215# then
            if regupd then
              regs(16#22C#) <= regs(16#22C#) and not cpu_din;
            end if;

          elsif idx <= 559 then
            regs(idx) <= cpu_din;
          end if;
        end if;

        -- Retire queued key-ons one channel per clock, lowest number first
        kidx := 8;
        for k in 7 downto 0 loop
          if keyon_req(k) = '1' then kidx := k; end if;
        end loop;
        if kidx < 8 then
          regs(kidx*16#20# + 16#0C#) <= pos_latch(kidx*3 + 0);
          regs(kidx*16#20# + 16#0D#) <= pos_latch(kidx*3 + 1);
          regs(kidx*16#20# + 16#0E#) <= pos_latch(kidx*3 + 2);
          keyon_req(kidx) <= '0';
        end if;

        if cpu_re = '1' then
          idx := to_integer(unsigned(cpu_addr));
          if idx <= 559 then
            cpu_dout <= regs(idx);
          else
            cpu_dout <= (others => '0');
          end if;
        end if;

        -- -------------------------------------------------------------
        -- the sound engine
        -- -------------------------------------------------------------
        state_dbg <= std_logic_vector(to_unsigned(state_t'pos(state), 5));
        ch_dbg    <= std_logic_vector(to_unsigned(ch, 3));

        -- ST_IDLE takes one tick: the one arriving now, or a pending one
        if state = ST_IDLE then
          if sample_tick = '0' and tick_pend > 0 then
            tick_pend <= tick_pend - 1;
          end if;
        elsif sample_tick = '1' and tick_pend < TICK_MAX then
          tick_pend <= tick_pend + 1;
        end if;

        case state is

          when ST_IDLE =>
            if sample_tick = '1' or tick_pend > 0 then
              -- 0x22F bit 0 enables PCM as a whole
              if regs(16#22F#)(0) = '1' then
                rv_raddr <= rv_pos;
                state    <= ST_RV_RD;
              else
                out_l     <= (others => '0');
                out_r     <= (others => '0');
                out_valid <= '1';
              end if;
            end if;

          when ST_RV_RD =>
            state <= ST_RV_INIT;

          when ST_RV_INIT =>
            -- Start the sample from the reverb word read last time, keep the
            -- one at rp for the next, and empty that slot
            acc_l    <= resize(signed(rv_prev), 24);
            acc_r    <= resize(signed(rv_prev), 24);
            rv_prev  <= rv_rdata;
            rv_waddr <= rv_pos;
            rv_wdata <= (others => '0');
            rv_we    <= '1';
            ch       <= 0;
            state    <= ST_CH_BEGIN;

          when ST_CH_BEGIN =>
            -- Look up the volume and pan tables for this channel. ST_LOAD then
            -- only has the multiply to do. This runs whether or not the
            -- channel is playing; when it is not, the result is simply unused.
            base    := ch_base(ch);
            vol_i   := to_integer(unsigned(regs(base+3)));
            pan_raw := to_integer(unsigned(regs(base+5)));
            -- DJ Main uses 0x81-0x8F; other boards use 0x11-0x1F
            if pan_raw >= 16#81# and pan_raw <= 16#8F# then
              pan_i := pan_raw - 16#81#;
            elsif pan_raw >= 16#11# and pan_raw <= 16#1F# then
              pan_i := pan_raw - 16#11#;
            else
              pan_i := 16#18# - 16#11#;
            end if;
            vol_q  <= to_unsigned(VOLTAB(vol_i), 16);
            panl_q <= to_unsigned(PANTAB(pan_i), 16);
            panr_q <= to_unsigned(PANTAB(14 - pan_i), 16);

            if regs(16#22C#)(ch) = '1' then
              state <= ST_LOAD;
            else
              state <= ST_NEXT_CH;
            end if;

          when ST_LOAD =>
            base := ch_base(ch);
            tb   := typ_base(ch);

            -- 24-bit pitch, used as-is whatever the sample format. MAME does
            -- shift position and fraction left by one for DPCM, but that is a
            -- change of coordinates so the lowest position bit can select the
            -- nibble; it does not change the rate (the fraction shifts too).
            -- Do not double the step for DPCM; that plays it at 2x.
            delta_v <= signed(resize(cat24(regs(base+2), regs(base+1),
                                           regs(base+0)), 32));

            -- Sample format: bits 3-2 are 00=8-bit PCM, 01=16-bit PCM, 10=4-bit DPCM
            is16   <= regs(tb)(2) and not regs(tb)(3);
            isdpcm <= regs(tb)(3) and not regs(tb)(2);
            -- looping enabled
            do_loop <= regs(tb+1)(0);

            -- reverse playback (bit 5)
            if regs(tb)(5) = '1' then
              if regs(tb)(2) = '1' then pdelta <= to_signed(-2, 3); else pdelta <= to_signed(-1, 3); end if;
              fdelta <= to_signed(16#10000#, 32);
            else
              if regs(tb)(2) = '1' then pdelta <= to_signed(2, 3); else pdelta <= to_signed(1, 3); end if;
              fdelta <= to_signed(-16#10000#, 32);
            end if;

            -- Volume and pan. The tables were already looked up in
            -- ST_CH_BEGIN, so only the multiply is left here.
            lvol <= mulq15(vol_q, panl_q);
            rvol <= mulq15(vol_q, panr_q);

            state <= ST_MIX_PREP;

          when ST_MIX_PREP =>
            base   := ch_base(ch);
            regpos := cat24(regs(base+16#0E#), regs(base+16#0D#), regs(base+16#0C#));
            -- if the position in the registers moved, restart playback there
            if regpos /= ch_pos(ch) then
              cur_pos <= regpos;
              cur_nib <= '0';
              -- MAME clears the fraction when playback starts and then adds
              -- delta on that same sample, advancing by one step. Leaving it
              -- at 0 here delays the attack by a sample and inserts an extra
              -- silent one.
              cur_frc <= delta_v;
              cur_val <= (others => '0');
              cur_pvl <= (others => '0');
            else
              cur_pos <= ch_pos(ch);
              cur_nib <= ch_nib(ch);
              cur_frc <= ch_frac(ch);
              cur_val <= ch_val(ch);
              cur_pvl <= ch_pval(ch);
            end if;
            retried <= '0';
            state   <= ST_ADVANCE;

          when ST_ADVANCE =>
            -- Advance the fraction by one output sample and move the position
            -- once per carry
            if cur_frc < 0 or cur_frc > 16#FFFF# then
              cur_frc <= cur_frc + fdelta;
              cur_pvl <= cur_val;
              -- Work out the step first so there is a single addition. A
              -- separate add or subtract per case builds several 24-bit adders
              -- and does not make timing at 96MHz.
              if isdpcm = '1' then
                -- One step is one nibble. Moving within the same byte leaves
                -- the address alone. Reverse playback walks high to low.
                cur_nib <= not cur_nib;
                if (pdelta < 0 and cur_nib = '1') or
                   (pdelta >= 0 and cur_nib = '0') then
                  step := to_signed(0, 3);
                else
                  step := pdelta;
                end if;
              else
                step := pdelta;
              end if;
              npos := cur_pos + unsigned(resize(step, 24));
              cur_pos <= npos;
              w_addr  <= npos;
              w_req   <= '1';
              state   <= ST_FETCH_LO;
            else
              state <= ST_ACCUM;
            end if;

          when ST_FETCH_LO =>
            if b_ack = '1' then
              smp_lo <= b_data;
              -- for DPCM, look the step up here
              if cur_nib = '1' then
                dpcm_d <= DPCM_TBL(to_integer(unsigned(b_data(7 downto 4))));
              else
                dpcm_d <= DPCM_TBL(to_integer(unsigned(b_data(3 downto 0))));
              end if;
              if is16 = '1' then
                w_addr <= cur_pos + 1;
                w_req  <= '1';
                state  <= ST_FETCH_HI;
              else
                w_req <= '0';
                state <= ST_EVAL;
              end if;
            end if;

          when ST_FETCH_HI =>
            if b_ack = '1' then
              w_req <= '0';
              cur_val <= cat16(b_data, smp_lo);
              state   <= ST_EVAL;
            end if;

          when ST_EVAL =>
            base := ch_base(ch);
            if isdpcm = '1' then
              -- add the step to the previous value, saturating to 16 bits
              sum := resize(cur_pvl, 17) + resize(dpcm_d, 17);
              if    sum >  32767 then cur_val <= to_signed( 32767, 16);
              elsif sum < -32768 then cur_val <= to_signed(-32768, 16);
              else  cur_val <= resize(sum, 16);
              end if;
            elsif is16 = '0' then
              cur_val <= samp8(smp_lo);
            end if;

            -- End marker: 0x88 for DPCM, 0x80 for 8-bit, 0x8000 for 16-bit
            if (isdpcm = '1' and smp_lo = x"88") or
               (is16 = '1' and cat16(b_data, smp_lo) = x"8000") or
               (isdpcm = '0' and is16 = '0' and smp_lo = x"80") then
              if do_loop = '1' and retried = '0' then
                -- jump to the loop point and read once more
                retried <= '1';
                cur_nib <= '0';
                cur_pos <= cat24(regs(base+16#0A#), regs(base+16#09#), regs(base+16#08#));
                w_addr  <= cat24(regs(base+16#0A#), regs(base+16#09#), regs(base+16#08#));
                w_req   <= '1';
                state   <= ST_FETCH_LO;
              else
                -- key off and move to the next channel
                regs(16#22C#)(ch) <= '0';
                koff_pos <= cur_pos;
                koff_val <= std_logic_vector(cat16(b_data, smp_lo));
                koff_ch  <= to_unsigned(ch, 4);
                koff_st  <= cat24(regs(base+16#0A#), regs(base+16#09#),
                                  regs(base+16#08#));
                koff_ev  <= '1';
                if koff_cnt /= x"FF" then koff_cnt <= koff_cnt + 1; end if;
                state <= ST_WRITEBACK;
              end if;
            else
              retried <= '0';
              state   <= ST_ADVANCE;
            end if;

          when ST_ACCUM =>
            prod  := resize(cur_val * signed('0' & lvol(14 downto 0)), 32);
            acc_l <= acc_l + resize(prod(30 downto 15), 24);
            prod  := resize(cur_val * signed('0' & rvol(14 downto 0)), 32);
            acc_r <= acc_r + resize(prod(30 downto 15), 24);
            state <= ST_RV_ADDR;

          when ST_RV_ADDR =>
            -- Where this channel's reverb word goes, and its send level
            base := ch_base(ch);
            bsum := resize(unsigned(regs(base+3)), 9) + unsigned(regs(base+4));
            if bsum(8) = '1' then
              rv_bval <= x"FF";
            else
              rv_bval <= bsum(7 downto 0);
            end if;
            rv_del <= unsigned(regs(base+7)) & unsigned(regs(base+6)(7 downto 3));
            absv   := abs(resize(cur_val, 17));
            rv_mag <= unsigned(absv(15 downto 0));
            rv_neg <= cur_val(15);
            state  <= ST_RV_LOOK;

          when ST_RV_LOOK =>
            rv_q  <= REVTAB(to_integer(rv_bval));
            rv_slot  <= rv_del + (rv_pos(11 downto 0) & '0');
            rv_raddr <= rv_del + (rv_pos(11 downto 0) & '0');
            state <= ST_RV_MUL1;

          when ST_RV_MUL1 =>
            rv_p1 <= rv_mag * unsigned(rv_q(17 downto 0));
            state <= ST_RV_MUL2;

          when ST_RV_MUL2 =>
            rv_p2 <= rv_mag * unsigned(rv_q(35 downto 18));
            state <= ST_RV_SUM;

          when ST_RV_SUM =>
            -- (p2 * 2^18 + p1) >> 36, truncated toward zero
            mag := resize(rv_p2, 35) + resize(rv_p1(33 downto 18), 35);
            if rv_neg = '1' then
              rv_w <= -signed(mag(33 downto 18));
            else
              rv_w <= signed(mag(33 downto 18));
            end if;
            state <= ST_RV_WRITE;

          when ST_RV_WRITE =>
            -- 16-bit wrap-around add into the slot
            rv_waddr <= rv_slot;
            rv_wdata <= std_logic_vector(signed(rv_rdata) + rv_w);
            rv_we    <= '1';
            state <= ST_WRITEBACK;

          when ST_WRITEBACK =>
            base := ch_base(ch);
            ch_pos(ch)  <= cur_pos;
            ch_nib(ch)  <= cur_nib;
            ch_frac(ch) <= cur_frc + delta_v;   -- advance for the next sample
            ch_val(ch)  <= cur_val;
            ch_pval(ch) <= cur_pvl;
            -- write the current position back; the game reads it
            if regupd then
              regs(base+16#0C#) <= std_logic_vector(cur_pos( 7 downto 0));
              regs(base+16#0D#) <= std_logic_vector(cur_pos(15 downto 8));
              regs(base+16#0E#) <= std_logic_vector(cur_pos(23 downto 16));
            end if;
            state <= ST_NEXT_CH;

          when ST_NEXT_CH =>
            if ch = 7 then
              state <= ST_OUTPUT;
            else
              ch    <= ch + 1;
              state <= ST_CH_BEGIN;
            end if;

          when ST_OUTPUT =>
            -- saturate to 16 bits and output
            if acc_l > 32767 then
              out_l <= x"7FFF";
            elsif acc_l < -32768 then
              out_l <= x"8000";
            else
              out_l <= std_logic_vector(acc_l(15 downto 0));
            end if;

            if acc_r > 32767 then
              out_r <= x"7FFF";
            elsif acc_r < -32768 then
              out_r <= x"8000";
            else
              out_r <= std_logic_vector(acc_r(15 downto 0));
            end if;

            out_valid <= '1';
            rv_pos    <= rv_pos + 1;
            state     <= ST_IDLE;

        end case;
      end if;
    end if;
  end process;

  rv_mem : process (clk)
  begin
    if rising_edge(clk) then
      if rv_we = '1' then
        rv_ram(to_integer(rv_waddr)) <= rv_wdata;
      end if;
      rv_rdata <= rv_ram(to_integer(rv_raddr));
    end if;
  end process;

  -- --------------------------------------------------------------------
  -- The prefetch buffer itself. It takes the state machine's single-byte
  -- request (w_addr / w_req), answers straight away if the byte is held, and
  -- otherwise reads 8 bytes from SDRAM first.
  -- --------------------------------------------------------------------
  prefetch : process (clk)
    variable tag  : std_logic_vector(20 downto 0);
    variable byi  : integer range 0 to 7;
    variable c    : integer range 0 to 7;
  begin
    if rising_edge(clk) then
      if reset = '1' then
        pf_state <= PF_IDLE;
        pf_val   <= (others => '0');
        wave_req_i <= '0';
        b_ack    <= '0';

      else
        b_ack <= '0';

        -- drop everything when the CPU writes wave RAM
        if wave_inv = '1' then
          pf_val <= (others => '0');
        end if;

        c   := ch;
        tag := std_logic_vector(w_addr(23 downto 3));
        byi := to_integer(w_addr(2 downto 0));

        case pf_state is

          when PF_IDLE =>
            if w_req = '1' and b_ack = '0' then
              if pf_val(c) = '1' and pf_tag(c) = tag then
                -- already held; no SDRAM access
                b_data <= pf_data(c)(8 * (7 - byi) + 7 downto 8 * (7 - byi));
                b_ack  <= '1';
              else
                wave_addr <= std_logic_vector(w_addr(23 downto 3)) & "000";
                wave_req_i  <= '1';
                pf_state  <= PF_RD0;
              end if;
            end if;

          when PF_RD0 =>
            if wave_ack = '1' then
              pf_data(c)(63 downto 32) <= wave_data;
              wave_addr <= std_logic_vector(w_addr(23 downto 3)) & "100";
              wave_req_i  <= '0';
              pf_state  <= PF_RD1;
            end if;

          when PF_RD1 =>
            -- Do not raise the request on the clock right after an ack, so it
            -- cannot be accepted twice.
            wave_req_i <= '1';
            if wave_ack = '1' and wave_req_i = '1' then
              pf_data(c)(31 downto 0) <= wave_data;
              wave_req_i  <= '0';
              pf_tag(c) <= tag;
              pf_val(c) <= '1';
              pf_state  <= PF_DONE;
            end if;

          when PF_DONE =>
            -- the buffer is filled, so answer the byte now
            b_data   <= pf_data(c)(8 * (7 - byi) + 7 downto 8 * (7 - byi));
            b_ack    <= '1';
            pf_state <= PF_IDLE;

        end case;
      end if;
    end if;
  end process;

  dbg_koff_ch  <= std_logic_vector(koff_ch);
  dbg_koff_cnt <= std_logic_vector(koff_cnt);
  dbg_koff_pos <= std_logic_vector(koff_pos);
  dbg_koff_val <= koff_val;
  dbg_pos0     <= std_logic_vector(ch_pos(0));
  dbg_koff_ev  <= koff_ev;
  dbg_koff_st  <= std_logic_vector(koff_st);

end architecture;
