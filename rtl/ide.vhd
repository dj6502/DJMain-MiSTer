-- ---------------------------------------------------------------------------
-- IDE (ATA) interface
--
-- Register accesses of bm2ndmix measured on MAME:
--   only three commands are ever used
--     0xEF SET FEATURES        2x   (transfer mode; the payload does not matter)
--     0xC6 SET MULTIPLE MODE   1x   (seccount = 0x10, 16 sectors per block)
--     0xC4 READ MULTIPLE     131x   (seccount = 0x00 means 256 sectors)
--   IDENTIFY (0xEC) is never issued, and there are no writes at all
--   LBA is 28-bit; DEV/HEAD is always 0xE0 (LBA mode, master)
--   A soft reset is done by writing 0x0C then 0x08 to device control. nIEN=0,
--   so interrupts stay enabled
--   The drive interrupt is IRQ1 (VBlank is IRQ4)
--   16.00MB is transferred in total, exactly the size of the wave RAM
--
-- 4th MIX and later also use 0xF2 SECURITY UNLOCK, which passes a 512-byte
-- block as data writes: word 0 bit 0 says user (0) or master (1), words 1-16
-- are the 32-byte password. The drive model implements SECURITY UNLOCK and
-- compares the user password with the 256-bit key input. Only the part the
-- games use is implemented:
--   sec_req = 0   the drive has no password set; reads work, and 0xF2 with
--                 a user password succeeds whatever it holds
--   sec_req = 1   the drive starts locked and every read aborts until 0xF2
--                 with the user password matching key (all 32 bytes, and
--                 key_valid set) unlocks it
--   a master unlock always fails (the core holds no master password); THE
--   FINAL sends one first and relies on the failure as a boot-time check
--   a failed unlock answers ERR/ABRT and counts; after 5, 0xF2 aborts at once
--   0xF1 / 0xF3 / 0xF6 abort (no game issues them)
-- The lock state and the count are reset only by reset (power-on, or loading
-- the MRA), not by a soft reset through device control. MAME 0.289 on
-- bm4thmix: a correct password gives status 0x50 and the reads follow; one
-- word changed gives 0x51 and the game issues nothing more. The game never
-- reads the error register.
--
-- The core holds no password value; key is an input.
--
-- DRQ is raised only after a whole block has been buffered, so once it is up
-- the full block can be handed over without ever running dry. That is what a
-- real ATA drive does.
-- ---------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity ide is
  generic (
    BUF_SECT : integer := 16      -- sectors buffered, i.e. one block
  );
  port (
    clk   : in  std_logic;
    reset : in  std_logic;

    -- ATA registers; a_sel indexes from 0x1F0
    --   0=DATA 1=FEATURE/ERROR 2=SECCNT 3=LBA0 4=LBA1 5=LBA2 6=DEV/HEAD 7=CMD/STATUS
    a_sel  : in  std_logic_vector(2 downto 0);
    a_alt  : in  std_logic;                       -- 1 selects 0x3F6 (device control / alt status)
    a_din  : in  std_logic_vector(15 downto 0);
    a_dout : out std_logic_vector(15 downto 0);
    a_we   : in  std_logic;
    a_re   : in  std_logic;

    irq    : out std_logic;

    -- ATA security (see the header). key holds words 1-16 of the 0xF2 block,
    -- word 1 in bits 255..240.
    sec_req   : in  std_logic := '0';
    key_valid : in  std_logic := '0';
    key       : in  std_logic_vector(255 downto 0) := (others => '0');

    -- Disk side: one sector (512 bytes = 256 16-bit words) at a time
    d_lba  : out std_logic_vector(27 downto 0);
    d_req  : out std_logic;                       -- give me one sector
    d_data : in  std_logic_vector(15 downto 0);
    d_wr   : in  std_logic;                       -- one word is valid
    d_done : in  std_logic                        -- the sector has been delivered
  );
end entity;

architecture rtl of ide is

  signal status  : std_logic_vector(7 downto 0) := x"50";  -- DRDY | DSC
  signal error   : std_logic_vector(7 downto 0) := x"00";
  signal seccnt  : std_logic_vector(7 downto 0) := x"00";
  signal lba0    : std_logic_vector(7 downto 0) := x"00";
  signal lba1    : std_logic_vector(7 downto 0) := x"00";
  signal lba2    : std_logic_vector(7 downto 0) := x"00";
  signal devhead : std_logic_vector(7 downto 0) := x"E0";
  signal devctl  : std_logic_vector(7 downto 0) := x"00";
  signal blkcnt  : integer range 1 to 256 := 1;   -- value from SET MULTIPLE MODE

  -- Buffer: BUF_SECT * 256 words of 16 bits
  constant BUF_W : integer := BUF_SECT * 256;
  type buf_t is array (0 to BUF_W-1) of std_logic_vector(15 downto 0);
  signal buf : buf_t;
  signal wptr : integer range 0 to BUF_W := 0;   -- words buffered
  signal rptr : integer range 0 to BUF_W := 0;   -- words handed out

  signal lba      : unsigned(27 downto 0) := (others => '0');
  signal remain   : integer range 0 to 256 := 0; -- sectors still to read
  signal this_blk : integer range 0 to 256 := 0; -- sectors in the block being filled
  signal got      : integer range 0 to 256 := 0; -- sectors filled so far

  type state_t is (ST_IDLE, ST_FILL, ST_FILL_WAIT, ST_XFER,
                   ST_OUT_WAIT);
  signal state : state_t := ST_IDLE;

  signal irq_r : std_logic := '0';
  -- On the clock a command is written, irq_r is always cleared. Setting it on
  -- that same clock would leave it at 1 with no rising edge, so no interrupt is
  -- seen; the set is deferred to the next clock instead.
  signal irq_set_d : std_logic := '0';

  -- Counts the 512 bytes taken in by SECURITY UNLOCK (F2)
  signal outcnt : integer range 0 to 256 := 0;
  -- Bit 0 of the first word received. Per ATA, 0 = user password, 1 = master.
  -- A real drive only has the user password set, so a master unlock fails, and
  -- THE FINAL uses that failure as a boot-time check.
  signal unlock_master : std_logic := '0';

  -- Security state
  constant MAX_FAILS : integer := 5;   -- unlock attempts before 0xF2 aborts at once
  signal locked   : std_logic := '0';
  signal fails    : integer range 0 to MAX_FAILS := 0;
  signal key_bad  : std_logic := '0';  -- a password word did not match

begin

  irq   <= irq_r and (not devctl(1));   -- held off while nIEN is set
  d_lba <= std_logic_vector(lba);

  process (clk)
    variable cmd : std_logic_vector(7 downto 0);
  begin
    if rising_edge(clk) then
      if reset = '1' then
        status  <= x"50";
        state   <= ST_IDLE;
        irq_r   <= '0';
        d_req   <= '0';
        blkcnt  <= 1;
        devctl  <= x"00";
        wptr    <= 0;
        rptr    <= 0;
        irq_set_d <= '0';
        locked  <= sec_req;
        fails   <= 0;

      else
        -- Raise an interrupt requested on the previous clock. A command write
        -- later in this process overrides it with irq_r <= '0', so a command
        -- arriving on the same clock keeps it low and it goes high one clock
        -- later.
        if irq_set_d = '1' then irq_r <= '1'; end if;
        irq_set_d <= '0';

        -- ----------------------------------------------------------
        -- register writes
        -- ----------------------------------------------------------
        if a_we = '1' then
          if a_alt = '1' then
            -- device control; bit 2 is soft reset
            devctl <= a_din(7 downto 0);
            if a_din(2) = '1' then
              status <= x"50";
              state  <= ST_IDLE;
              irq_r  <= '0';
              d_req  <= '0';
              wptr   <= 0;
              rptr   <= 0;
            end if;

          else
            case a_sel is
              when "000" =>
                -- write to the data register (the SECURITY UNLOCK password block)
                if state = ST_OUT_WAIT then
                  if outcnt = 0 then
                    unlock_master <= a_din(0);
                    key_bad <= not key_valid;
                  elsif outcnt <= 16 then
                    if a_din /= key(255 - 16 * (outcnt - 1) downto 240 - 16 * (outcnt - 1)) then
                      key_bad <= '1';
                    end if;
                  end if;
                  if outcnt = 255 then
                    -- unlock only with the matching user password
                    if unlock_master = '1' or (sec_req = '1' and key_bad = '1') then
                      status <= x"51";     -- DRDY | DSC | ERR
                      error  <= x"04";     -- ABRT
                      if fails < MAX_FAILS then fails <= fails + 1; end if;
                    else
                      status <= x"50";     -- drop DRQ, done
                      locked <= '0';
                    end if;
                    irq_r  <= '1';
                    state  <= ST_IDLE;
                  else
                    outcnt <= outcnt + 1;
                  end if;
                end if;

              when "001" => null;  -- FEATURES: no command used here reads it
              when "010" => seccnt  <= a_din(7 downto 0);
              when "011" => lba0    <= a_din(7 downto 0);
              when "100" => lba1    <= a_din(7 downto 0);
              when "101" => lba2    <= a_din(7 downto 0);
              when "110" => devhead <= a_din(7 downto 0);

              when others =>
                -- command register
                cmd := a_din(7 downto 0);
                irq_r <= '0';
                case cmd is

                  when x"C4" | x"20" =>
                    -- READ MULTIPLE / READ SECTORS
                    if locked = '1' then
                      -- a locked drive refuses to read
                      status <= x"51";     -- DRDY | DSC | ERR
                      error  <= x"04";     -- ABRT
                      irq_set_d <= '1';
                    else
                      -- a seccount of 0 means 256 sectors
                      if seccnt = x"00" then remain <= 256;
                      else remain <= to_integer(unsigned(seccnt)); end if;
                      lba <= unsigned(devhead(3 downto 0)) &
                             unsigned(lba2) & unsigned(lba1) & unsigned(lba0);
                      status <= x"90";       -- BSY | DSC
                      wptr   <= 0;
                      rptr   <= 0;
                      got    <= 0;
                      state  <= ST_FILL;
                    end if;

                  when x"C6" =>
                    -- SET MULTIPLE MODE
                    if seccnt = x"00" then blkcnt <= 256;
                    else blkcnt <= to_integer(unsigned(seccnt)); end if;
                    status <= x"50";
                    irq_set_d <= '1';

                  when x"EF" | x"91" | x"E7" | x"10" =>
                    -- SET FEATURES / INIT DEV PARAMS / FLUSH CACHE / RECALIBRATE
                    -- accepting them is all that is needed
                    status <= x"50";
                    irq_set_d <= '1';

                  when x"F2" =>
                    -- SECURITY UNLOCK: take in the 512 bytes, checked above
                    if fails < MAX_FAILS then
                      status <= x"58";     -- DRDY | DSC | DRQ
                      outcnt <= 0;
                      state  <= ST_OUT_WAIT;
                    else
                      status <= x"51";     -- DRDY | DSC | ERR
                      error  <= x"04";     -- ABRT
                      irq_set_d <= '1';
                    end if;

                  when others =>
                    -- an unknown command comes back as an error
                    status <= x"51";       -- DRDY | DSC | ERR
                    error  <= x"04";       -- ABRT
                    irq_set_d <= '1';

                end case;
            end case;
          end if;
        end if;

        -- ----------------------------------------------------------
        -- register reads
        -- ----------------------------------------------------------
        if a_re = '1' then
          if a_alt = '1' then
            a_dout <= x"00" & status;      -- alt status does not clear the interrupt
          else
            case a_sel is
              when "000" =>
                a_dout <= buf(rptr);
                if state = ST_XFER then
                  if rptr = wptr - 1 then
                    -- this block has been handed over
                    if remain = 0 then
                      status <= x"50";
                      state  <= ST_IDLE;
                    else
                      status <= x"90";
                      wptr   <= 0;
                      rptr   <= 0;
                      got    <= 0;
                      state  <= ST_FILL;
                    end if;
                  else
                    rptr <= rptr + 1;
                  end if;
                end if;

              when "001" => a_dout <= x"00" & error;
              when "010" => a_dout <= x"00" & seccnt;
              when "011" => a_dout <= x"00" & lba0;
              when "100" => a_dout <= x"00" & lba1;
              when "101" => a_dout <= x"00" & lba2;
              when "110" => a_dout <= x"00" & devhead;
              when others =>
                a_dout <= x"00" & status;
                irq_r  <= '0';             -- reading status clears the interrupt
            end case;
          end if;
        end if;

        -- ----------------------------------------------------------
        -- filling from the disk
        -- ----------------------------------------------------------
        case state is

          when ST_FILL =>
            -- Buffer one block, or whatever is left if that is smaller
            if got = 0 then
              if remain < blkcnt then this_blk <= remain;
              elsif blkcnt > BUF_SECT then this_blk <= BUF_SECT;
              else this_blk <= blkcnt; end if;
            end if;
            d_req <= '1';
            state <= ST_FILL_WAIT;

          when ST_FILL_WAIT =>
            if d_wr = '1' then
              buf(wptr) <= d_data;
              wptr <= wptr + 1;
            end if;
            if d_done = '1' then
              d_req  <= '0';
              lba    <= lba + 1;
              remain <= remain - 1;
              if got + 1 >= this_blk then
                got    <= 0;
                status <= x"58";           -- DRDY | DSC | DRQ
                irq_r  <= '1';
                state  <= ST_XFER;
              else
                got   <= got + 1;
                state <= ST_FILL;
              end if;
            end if;

          when others => null;

        end case;
      end if;
    end if;
  end process;

end architecture;
