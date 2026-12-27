# Rang buoc thoi gian - nghich luu 3 pha SPWM + AGD (my_PWM.vhd)
create_clock -name clock_50 -period 20.000 [get_ports {clock_50}]
derive_pll_clocks
derive_clock_uncertainty
# Cong tac la tin hieu cham, da dong bo 2 tang trong thiet ke
set_false_path -from [get_ports {Switch[*] SW_RUN}]
# Chan ra mach lai: lech giua cac chan vai ns, nho hon 1 khe 10 ns -> khong rang buoc
set_false_path -to [get_ports {gd_in* gd_EN* LED[*]}]
