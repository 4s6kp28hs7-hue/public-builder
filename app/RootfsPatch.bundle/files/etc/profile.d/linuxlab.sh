export BROWSER=/usr/bin/xdg-open USE_BUILTIN_RIPGREP=0 DISABLE_AUTOUPDATER=1
export NODE_COMPILE_CACHE=/root/.cache/node GEMINI_CLI_NO_RELAUNCH=true LANG=C.UTF-8
[ -s /mnt/ipad/.timezone ] && export TZ="$(cat /mnt/ipad/.timezone)"
# tests in the simulator: commands to run once in the first shell
[ -s /mnt/ipad/.autorun ] && mv /mnt/ipad/.autorun /tmp/autorun && . /tmp/autorun
