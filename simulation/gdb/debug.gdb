# gdb startup commands, run by simulation/run.sh once gdb is connected to the simulator
# (run.sh does `target remote :<GDB_PORT>` and picks the layout, so don't add those here).
break *0
