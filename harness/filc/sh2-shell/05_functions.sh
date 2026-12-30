f() {
  local x="$1"
  local y="${2:-default}"
  echo "f:$x:$y:$#"
  return 3
}
f one
echo "rc=$?"
f two custom extra
echo "rc=$?"
g() {
  local n=$1
  echo $(( n * n ))
}
g 7
exit 0
