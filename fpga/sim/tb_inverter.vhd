-- tb_inverter.vhd - self-checking testbench for the blocks in ../my_PWM.vhd
--
-- Checks:
--   1. inv_runctl does not start if the switch is already at RUN after power-up.
--   2. The two transistors of a phase are never commanded on together, and the
--      gap between them is at least the dead time DT_NS.
--   3. In active mode the enable codes follow the schedule in inv_cfg, and the
--      driver inputs follow the enables after IN_DELAY_NS.
--   4. Stopping forces every channel to the off state.
--
-- The PLL is not simulated: the blocks are driven directly by a 100 MHz clock.
library ieee;
use ieee.std_logic_1164.all;
use std.textio.all;
use work.inv_cfg.all;

entity tb_inverter is
  generic (RUN_TIME : time := 5 ms);
end entity tb_inverter;

architecture sim of tb_inverter is
  constant TCLK : time := 10 ns;
  constant DT   : time := DT_NS * 1 ns;
  type bus6_t is array (1 to 6) of code_t;

  signal clk     : std_logic := '0';
  signal done    : boolean := false;
  signal ready   : std_logic := '0';
  signal sw      : std_logic := RUN_LEVEL;
  signal run     : std_logic;
  signal cmd     : std_logic_vector(1 to 6);
  signal g_in    : bus6_t;
  signal g_en    : bus6_t;
  type time3_t is array (0 to 2) of time;
  type nat3_t  is array (0 to 2) of natural;
  type nat6_t  is array (1 to 6) of natural;
  signal shortest : time3_t := (others => 1 ms);
  signal gaps     : nat3_t := (others => 0);
  signal edges    : nat6_t := (others => 0);

  function to_str (c : std_logic_vector) return string is
    variable s : string(1 to c'length);
    variable k : positive := 1;
  begin
    for i in c'range loop
      if c(i) = '1' then s(k) := '1'; else s(k) := '0'; end if;
      k := k + 1;
    end loop;
    return s;
  end function;
begin
  clk <= not clk after TCLK / 2 when not done else '0';

  u_run : entity work.inv_runctl
    generic map (DEBOUNCE_CYC => 100)
    port map (clk => clk, ready => ready, sw => sw, mode_ok => '1', run => run);

  u_pwm : entity work.spwm3
    generic map (CLK_HZ => 100000000)
    port map (clk => clk, run => run,
              hu => cmd(1), lu => cmd(2), hv => cmd(3),
              lv => cmd(4), hw => cmd(5), lw => cmd(6));

  gen_ch : for i in 1 to 6 generate
    u_ch : entity work.agd_ch
      port map (clk => clk, ready => run, cmd => cmd(i), mode => 0,
                gd_in => g_in(i), gd_EN => g_en(i));
  end generate;

  stimulus : process
  begin
    wait for 100 ns;
    ready <= '1';
    wait for 5 us;
    assert run = '0'
      report "FAIL: started with the switch already at RUN" severity failure;
    sw <= not RUN_LEVEL;
    wait for 5 us;
    sw <= RUN_LEVEL;
    wait for 5 us;
    assert run = '1' report "FAIL: did not start" severity failure;

    wait for RUN_TIME;

    sw <= not RUN_LEVEL;
    wait for 5 us;
    assert run = '0' report "FAIL: did not stop" severity failure;
    for i in 1 to 6 loop
      assert g_in(i) = "0000" and g_en(i) = "1111"
        report "FAIL: channel not off after stop" severity failure;
    end loop;
    for i in 1 to 6 loop
      assert edges(i) > 0 report "FAIL: channel never switched" severity failure;
      report "channel " & integer'image(i) & ": " & integer'image(edges(i)) & " edges match the schedule";
    end loop;
    for p in 0 to 2 loop
      assert gaps(p) > 0 report "FAIL: no dead time measured" severity failure;
      report "phase " & integer'image(p + 1) & ": " & integer'image(gaps(p)) &
             " gaps, shortest " & time'image(shortest(p));
    end loop;
    report "ALL CHECKS PASSED";
    done <= true;
    wait;
  end process;

  -- Check 2: at the driver inputs of each phase
  gen_phase : for p in 0 to 2 generate
    dead_time : process
      variable off_t : time;
      variable last  : natural := 0;  -- which transistor was on last (1 or 2)
      type pair_t is array (1 to 2) of code_t;
      variable was, cur : pair_t := (others => "0000");
    begin
      wait on g_in(2*p+1), g_in(2*p+2);
      assert not (g_in(2*p+1) /= "0000" and g_in(2*p+2) /= "0000")
        report "FAIL: both transistors of a phase on" severity failure;
      cur := (g_in(2*p+1), g_in(2*p+2));
      for k in 1 to 2 loop
        if cur(k) = "0000" and was(k) = "1111" then
          off_t := now;
          last  := k;
        elsif cur(k) = "1111" and was(k) = "0000" and last = 3 - k then
          assert now - off_t >= DT
            report "FAIL: dead time too short: " & time'image(now - off_t) severity failure;
          gaps(p) <= gaps(p) + 1;
          if now - off_t < shortest(p) then shortest(p) <= now - off_t; end if;
        end if;
      end loop;
      was := cur;
    end process;
  end generate;

  -- Check 3: enable codes and input delay on every channel
  gen_sched : for i in 1 to 6 generate
    schedule : process
      constant S : sched_ns_t := SCHED_NS(0);
      variable t0 : time;
      variable level : std_logic;

      procedure expect (at_ns : natural; code : code_t) is
      begin
        wait for t0 + at_ns * 1 ns - now;
        assert g_en(i) = code
          report "FAIL: channel " & integer'image(i) & " at " & integer'image(at_ns) &
                 " ns: enable " & to_str(g_en(i)) & ", expected " & to_str(code)
          severity failure;
      end procedure;
    begin
      wait on cmd(i);
      level := cmd(i);
      -- cmd edge -> first new enable code: two clock cycles; sample mid-cycle
      wait for 2 * TCLK + TCLK / 2;
      t0 := now - TCLK / 2;
      -- skip an edge caused by stopping, or one that the next edge would cut short
      if run = '1' and cmd(i)'last_event > 2 * TCLK then
        if level = '1' then
          expect(5, S.on_pre);              expect(S.t2 - 5, S.on_pre);
          assert g_in(i) = "0000" report "FAIL: input too early" severity failure;
          expect(S.t2 + 5, S.on_mid);
          assert g_in(i) = "1111" report "FAIL: input too late" severity failure;
          expect(S.t3 - 5, S.on_mid);       expect(S.t3 + 5, S.steady);
        else
          expect(5, S.off_pre);             expect(IN_DELAY_NS - 5, S.off_pre);
          assert g_in(i) = "1111" report "FAIL: input too early" severity failure;
          expect(IN_DELAY_NS + 5, S.off_pre);
          assert g_in(i) = "0000" report "FAIL: input too late" severity failure;
          expect(S.t6 - 5, S.off_pre);      expect(S.t6 + 5, S.off_mid);
          expect(S.t7 - 5, S.off_mid);      expect(S.t7 + 5, S.steady);
        end if;
        edges(i) <= edges(i) + 1;
      end if;
    end process;
  end generate;

  -- Optional trace of phase U for plotting
  trace : process (cmd(1), cmd(2), g_in(1), g_en(1), g_in(2), g_en(2))
    file f : text open write_mode is "phase_u.csv";
    variable l : line;
  begin
    if now < 1 ms then
      write(l, integer'image(now / 1 ns) & "," & to_str(cmd(1 to 2)) & "," &
               to_str(g_in(1)) & "," & to_str(g_en(1)) & "," &
               to_str(g_in(2)) & "," & to_str(g_en(2)));
      writeline(f, l);
    end if;
  end process;
end architecture sim;
