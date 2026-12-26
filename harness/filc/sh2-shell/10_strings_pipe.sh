x=
echo "a=${x:-fallback}"
y=set
echo "b=${y:+alt}"
printf '%s\n' "line1" "line2" | while read -r l; do echo "got:$l"; done
echo done
cat <<'EOF'
plain $text
EOF
exit 0
