set -- one two three
echo "hash=$#"
p=$$
[ -n "$p" ] && echo pid-ok
case "$p" in
  ''|*[!0-9]*) echo pid-bad;;
  *) echo pid-num;;
esac
false
printf '%d\n' $?
echo "rc=$?"
false
echo "$?/$#"
exit 0
