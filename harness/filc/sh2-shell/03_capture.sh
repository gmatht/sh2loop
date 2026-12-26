x=$(echo hello)
echo "x=$x"
y=$(printf 'a\nb\n')
echo "y=$y"
z=$(false)
echo "z=$? [$z]"
w=$(exit 3)
echo "status=$? w=${w:-empty}"
out=$(echo one; echo two)
echo "$out"
exit 0
