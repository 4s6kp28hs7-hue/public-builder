S=/mnt/ipad; R=$S/ssh-report.txt
{
  apk update >/dev/null 2>&1; apk add openssh >/dev/null 2>&1
  echo "=== port 2222 taken by another program"; lab ssh nopassword
  ssh-keygen -q -t ed25519 -N '' -f /root/k; cat /root/k.pub > /root/.ssh/authorized_keys; chmod 700 /root/.ssh; chmod 600 /root/.ssh/authorized_keys
  O="-v -i /root/k -o BatchMode=yes -o ConnectTimeout=10 -o StrictHostKeyChecking=no"
  timeout 20 ssh $O -p 2244 root@127.0.0.1 'echo ANSWER' 2>&1 | grep -E "can continue|ANSWER|denied"
  echo "=== again"; lab ssh nopassword | sed -n 2p; pgrep sshd
  echo "=== closed, then a new shell"; pkill sshd; sleep 2; pgrep sshd || echo stopped; (. /etc/profile.d/linuxlab.sh); sleep 8; cat /run/linuxlab-port; timeout 20 ssh $O -p 2244 root@127.0.0.1 'echo ANSWER' 2>&1 | grep ANSWER
  echo "=== off"; lab ssh off; pgrep sshd || echo none; nc -w 3 127.0.0.1 2244 < /dev/null || echo "2244 closed"
} > $R 2>&1 < /dev/null
echo ok > $S/.fatto.txt
