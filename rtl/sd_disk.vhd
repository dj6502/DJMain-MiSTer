-- ---------------------------------------------------------------------------
-- Bridge between the IDE core and MiSTer's hps_io
--
-- On MiSTer the disk image on the SD card is read by the ARM side (Linux) and
-- handed to the FPGA through hps_io, one 512-byte sector (256 16-bit words) at
-- a time. The handshake is:
--   1. the core puts the wanted sector in sd_lba and raises sd_rd
--   2. the ARM side raises sd_ack; the core drops sd_rd
--   3. while sd_ack is high, one word arrives on every sd_buff_wr
--   4. sd_ack falls when the sector has been delivered
--
-- Watch the byte order. ATA data words are stored little-endian on disk (bytes
-- b0 b1 make the word b1b0), and hps_io's sd_buff_dout comes out in that same
-- order, so it can be passed straight through. Getting this wrong makes both
-- graphics and sound come out "almost right", which is hard to track down.
-- ---------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity sd_disk is
  port (
    clk   : in  std_logic;
    reset : in  std_logic;

    d_lba  : in  std_logic_vector(27 downto 0);
    d_req  : in  std_logic;
    d_data : out std_logic_vector(15 downto 0);
    d_wr   : out std_logic;
    d_done : out std_logic;

    sd_lba       : out std_logic_vector(31 downto 0);
    sd_rd        : out std_logic;
    sd_ack       : in  std_logic;
    sd_buff_dout : in  std_logic_vector(15 downto 0);
    sd_buff_wr   : in  std_logic;

    img_mounted : in  std_logic;
    img_size    : in  std_logic_vector(63 downto 0);
    mounted     : out std_logic
  );
end entity;

architecture rtl of sd_disk is
  -- ST_GAP is the point of this state machine. On the clock after d_done, the
  -- IDE core still has d_req high (it drops it on the clock after it sees
  -- d_done), so returning straight to ST_IDLE would request the same sector
  -- twice.
  type state_t is (ST_IDLE, ST_WAIT_ACK, ST_RECV, ST_DONE, ST_GAP);
  signal state : state_t := ST_IDLE;
  signal have  : std_logic := '0';
begin

  mounted <= have;

  process (clk)
  begin
    if rising_edge(clk) then
      -- Remember the mount outside of reset. Whether a disk is present is HPS
      -- state, not something a core reset may clear; clearing it on reset would
      -- leave the CPU unable to start after a momentary reset.
      if img_mounted = '1' then
        if unsigned(img_size) /= 0 then have <= '1'; else have <= '0'; end if;
      end if;

      if reset = '1' then
        state  <= ST_IDLE;
        sd_rd  <= '0';
        d_wr   <= '0';
        d_done <= '0';

      else
        d_wr   <= '0';
        d_done <= '0';

        case state is

          when ST_IDLE =>
            if d_req = '1' and have = '1' then
              sd_lba <= std_logic_vector(resize(unsigned(d_lba), 32));
              sd_rd  <= '1';
              state  <= ST_WAIT_ACK;
            end if;

          when ST_WAIT_ACK =>
            if sd_ack = '1' then
              sd_rd <= '0';
              state <= ST_RECV;
            end if;

          when ST_RECV =>
            if sd_buff_wr = '1' then
              d_data <= sd_buff_dout;
              d_wr   <= '1';
            end if;
            if sd_ack = '0' then
              state <= ST_DONE;
            end if;

          when ST_DONE =>
            d_done <= '1';
            state  <= ST_GAP;

          when ST_GAP =>
            if d_req = '0' then
              state <= ST_IDLE;
            end if;

        end case;
      end if;
    end if;
  end process;

end architecture;
