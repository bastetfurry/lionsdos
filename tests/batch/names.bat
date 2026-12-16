cd \
md d1
md d1\d2
echo aaa>a.txt
echo bbb>b.txt
echo ccc>c.dat
copy a.txt a2.txt>nul
copy a.txt d1>nul
copy a.txt d1\>nul
copy *.txt d1\d2>nul
copy *.txt d1\*.bak>nul
copy a.txt+b.txt joined>nul
copy a.txt+b.txt+c.dat>nul
copy d1\a.txt>nul
copy d1\d2\*.* d1\*.x>nul
copy /b t.com d1\t2.com>nul
copy t.com /b d1\t3.com>nul
copy b.txt d1\?z.*>nul
copy /b a.txt+b.txt joined2>nul
copy joined+a.txt joined3>nul
copy joined+a.txt joined4 /b>nul
copy /b t.com+t.com t4.com>nul
cd d1
copy \c.dat>nul
copy ..\c.dat d2\new.dat>nul
ren c.dat r1.dat
ren *.bak *.old
ren d2\new.dat newer.*
rename a.x ?q.y
del d2\a2.txt
del d2\newer.dat
erase b.x
md ..\d3
rd ..\d3
md gone
rd gone
cd ..
cd>\out\cd1
cd d1\d2
cd>\out\cd2
cd \
cd d1
cd ..
cd.
cd>\out\cd3
cd \d1\d2\..
cd>\out\cd4
cd\
del nothing.txt
