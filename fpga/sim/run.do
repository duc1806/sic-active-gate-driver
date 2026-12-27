# From this folder: vsim -c -do run.do
vlib work
vcom -93 ../my_PWM.vhd tb_inverter.vhd
vsim -c tb_inverter
run -all
quit -f
