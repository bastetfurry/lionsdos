@echo off
rem Runs on LionsDOS and MS-DOS 5; the files it leaves must be the same.
md \out
call flow one two,three;four=five /six "se ven"
call names
call redir
call vars
call drives
set o=\out\echo
call echo1
echo>>%o%
:: everything again after a program has overwritten the shell in memory
t /M
echo reloaded>\out\reload
t /M
call flow
cd \
t /LEND
