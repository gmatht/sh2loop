printf '%s-%d-%05d\n' abc 42 7
printf '[%10s]\n' hi
s=hello
case $s in
  he*) echo prefix;;
  *) echo other;;
esac
case $s in
  hello|world) echo exact;;
esac
v=abcdef
echo "${v#ab} ${v%ef} ${v:1:3} ${#v}"
u=${v^^}
echo "$u"
p=${v/def/XYZ}
echo "$p"
exit 0
