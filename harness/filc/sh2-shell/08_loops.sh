total=0
for i in 1 2 3 4; do
  total=$(( total + i ))
done
echo "total=$total"
n=0
while [ $n -lt 3 ]; do n=$(( n + 1 )); done
echo "n=$n"
until [ $n -le 0 ]; do n=$(( n - 1 )); done
echo "n=$n"
set -- a b c
echo "argc=$# first=$1"
shift
echo "after-shift=$# first=$1"
exit 0
