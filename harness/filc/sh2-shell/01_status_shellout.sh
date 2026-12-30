false
echo $?
true
echo $?
false
echo $(( ${?} + 1 ))
true
echo "rc=$?"
exit 0
