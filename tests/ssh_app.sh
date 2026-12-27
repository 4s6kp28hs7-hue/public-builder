#!/bin/sh
# Linux Lab: why ssh does not answer. Everything goes in /mnt/ipad/ssh-report.txt (no passwords in it)
S=/mnt/ipad; R=$S/ssh-report.txt; : > $R
p() { echo; echo "=== $(date +%T) $*"; }
command -v sshd >/dev/null || { apk update >/dev/null 2>&1; apk add openssh >/dev/null 2>&1; }
echo "Checking ssh, about 2 minutes..."
{
  p start; uname -a; cat /etc/motd | head -2; cat $S/.memory.txt; ls -la /dev/null /dev/urandom /dev/ptmx /run/sshd /var/empty /etc/ssh
  mkdir -p /root/.ssh; rm -f /root/lab_k /root/lab_k.pub; ssh-keygen -q -t ed25519 -N '' -C lab-check -f /root/lab_k; cat /root/lab_k.pub >> /root/.ssh/authorized_keys
  chmod 700 /root/.ssh; chmod 600 /root/.ssh/authorized_keys
  O="-v -i /root/lab_k -o BatchMode=yes -o ConnectTimeout=10 -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null"
  p processes; ps -o pid,ppid,stat,args
  p "the server that is already running"; timeout 20 ssh $O -p 2222 root@127.0.0.1 'echo ANSWER' 2>&1 | tail -n 12
  p "restarted"; lab ssh nopassword; timeout 20 ssh $O -p 2222 root@127.0.0.1 'echo ANSWER' 2>&1 | tail -n 12
  p processes; ps -o pid,ppid,stat,args
  p "server with its log"
  rm -f /tmp/sshd.txt; $(command -v sshd) -ddd -E /tmp/sshd.txt -p 2223 -f /etc/ssh/linuxlab_config > /dev/null 2>&1 &
  sleep 3; timeout 20 ssh $O -p 2223 root@127.0.0.1 'echo ANSWER' 2>&1 | tail -n 12
  p "log of the server"; tail -n 60 /tmp/sshd.txt
  if [ -e /tmp/location.pid ]; then
    p "without background location"; kill "$(cat /tmp/location.pid)"; rm -f /tmp/location.pid; sleep 1
    timeout 20 ssh $O -p 2222 root@127.0.0.1 'echo ANSWER' 2>&1 | tail -n 12
  fi
  p "plain server"; (echo HELLO | timeout 8 nc -l -p 2224 &) ; sleep 1; timeout 5 nc 127.0.0.1 2224 < /dev/null; echo "nc: $?"
  p kernel; dmesg 2>&1 | tail -n 150
  sed -i '/lab-check$/d' /root/.ssh/authorized_keys; rm -f /root/lab_k /root/lab_k.pub
  p end
} < /dev/null >> $R 2>&1
grep -q ANSWER $R && echo "ssh answered at least once"
echo "Done: Files > On My iPad > Linux Lab > Shared > ssh-report.txt"; echo ok > $S/.fatto.txt
