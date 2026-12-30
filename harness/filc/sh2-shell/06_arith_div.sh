a=12345
b=67
echo $(( a / b ))
echo $(( a % b ))
echo $(( -a / b ))
echo $(( -a % b ))
echo $(( a * b ))
n=-17
d=5
echo $(( n / d )) $(( n % d ))
x=7
x=$(( x + 3 * 4 - 2 ))
echo $x
echo $(( (a + b) * 2 ))
exit 0
