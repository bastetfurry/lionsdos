set o=\out\drives
dir q:>>%o%
type q:x>>%o%
del q:x>>%o%
copy q:x a:>>%o%
ren q:x y>>%o%
md q:\x>>%o%
rd q:\x>>%o%
cd q:\>>%o%
vol q:>>%o%
echo q: is a word>>%o%
