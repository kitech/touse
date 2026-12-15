set -x

mv haddy500 haddy500-bak ; ~/bprog/vlang-20261206-0.5.0/v -o haddy500 -skip-running -d curlfp haddy.vsh
if [ x"$?" == x"0" ]; then
	true
	#mv haddy503 haddy503-bak ; ~/bprog/vlang-503/vself.bak -d vc503 -o haddy503 -disable-explicit-mutability -cc gcc -skip-running -d curlfp  haddy.vsh
fi
