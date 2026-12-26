#!/bin/sh
set -eu
python3 "${HOME}/work/compare2.py"
python3 bash-o4/tools/check_frame_hud_tex.py "${HOME}/work/cmp-gpu-320.ppm"
python3 bash-o4/tools/check_frame_hud_tex.py "${HOME}/work/cmp-gpu-1280.ppm"
