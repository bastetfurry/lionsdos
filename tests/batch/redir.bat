cd \
set r=\out\redir
t plain>%r%
t one two three>>%r%
t /x b:file.ext *.c >> %r%
t "quoted > text" >>%r%
t>>%r%
t a.b c?d.e*>>%r%
t /P>>%r%
\t /P>>%r%
t a /b>>%r%
t/q r>>%r%
t.com dotted>>%r%
> %r%2 echo in front
echo.>>%r%2
echo. dot>>%r%2
echo  two  blanks >>%r%2
echo "a > b">>%r%2
echo on off>>%r%2
type t.txt>%r%3
type t.txt|t /U>%r%4
t /U<t.txt>%r%5
type t.txt | t /U | t /U >>%r%5
echo piped | t /U>>%r%5
type %r%2 | t /U>>%r%5
copy t.txt %r%6>nul
t /U<nul>%r%7
type nul>%r%8
