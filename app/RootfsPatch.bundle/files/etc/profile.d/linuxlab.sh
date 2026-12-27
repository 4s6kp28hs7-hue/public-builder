export BROWSER=/usr/bin/xdg-open USE_BUILTIN_RIPGREP=0 DISABLE_AUTOUPDATER=1
export NODE_COMPILE_CACHE=/root/.cache/node GEMINI_CLI_NO_RELAUNCH=true LANG=C.UTF-8
[ -s /mnt/ipad/.timezone ] && export TZ="$(cat /mnt/ipad/.timezone)"
# the door for Idle Pro, if it was opened with: lab ssh
[ -e /etc/ssh/linuxlab_on ] && (lab ssh start > /dev/null 2>&1 &)
# tests in the simulator: commands to run once in the first shell
[ -s /mnt/ipad/.autorun ] && mv /mnt/ipad/.autorun /tmp/autorun && . /tmp/autorun
