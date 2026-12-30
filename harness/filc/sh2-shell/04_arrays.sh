a=(alpha beta gamma)
echo "${a[0]} ${a[2]} ${#a[@]}"
a[1]=BETA
echo "${a[@]}"
declare -A m=([x]=1 [y]=two)
echo "${m[x]} ${m[y]} ${#m[@]}"
for k in x y; do echo "$k=${m[$k]}"; done
unset 'a[0]'
echo "len=${#a[@]}"
exit 0
