if echo hi | grep -q hi; then echo pipe-ok; fi
echo a | grep x >/dev/null 2>&1
echo "grep-rc=$?"
true && echo and-ok
false || echo or-ok
[ 3 -lt 5 ] && echo test-ok
if ! false; then echo not-ok; fi
x=foo
if [ "$x" = "foo" ]; then echo eq-ok; fi
exit 0
