S=/mnt/ipad
p() { echo "$(date +%T) $*" >> $S/passi.txt; }
p inizio
apk update >/dev/null 2>&1; apk add openssh >> $S/passi.txt 2>&1
p installato
lab ssh nopassword >> $S/passi.txt 2>&1
ssh-keygen -q -t ed25519 -N '' -f /root/k; cat /root/k.pub > /root/.ssh/authorized_keys; chmod 700 /root/.ssh; chmod 600 /root/.ssh/authorized_keys
ps -o pid,ppid,stat,args > $S/ps.txt 2>&1
O="-v -i /root/k -o BatchMode=yes -o ConnectTimeout=15 -o StrictHostKeyChecking=no"
p prova1; timeout 30 ssh $O -p 2222 root@127.0.0.1 'echo RISPOSTA1; uname -a' > $S/ssh1.txt 2>&1 < /dev/null; p "fine1 $?"
ps -o pid,ppid,stat,args >> $S/ps.txt 2>&1
$(command -v sshd) -ddd -E $S/sshd.txt -p 2223 -f /etc/ssh/linuxlab_config < /dev/null > /dev/null 2>&1 &
sleep 3
p prova2; timeout 30 ssh $O -p 2223 root@127.0.0.1 'echo RISPOSTA2; uname -a' > $S/ssh2.txt 2>&1 < /dev/null; p "fine2 $?"
p fatto; echo ok > $S/fatto.txt
