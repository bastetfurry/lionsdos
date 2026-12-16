set o=\out\flow%1
echo 0=%0 1=%1 2=%2 3=%3 4=%4 5=%5 6=%6 7=%7 8=%8 9=%9>%o%
shift
echo after shift 0=%0 1=%1 2=%2 8=%8>>%o%
shift
shift
echo after three 0=%0 1=%1 2=%2>>%o%
echo 100%% sure %%1>>%o%
if a==a echo equal>>%o%
if a == a echo equal with blanks>>%o%
if a==A echo wrong>>%o%
if not a==b echo not equal>>%o%
if "%nothing%"=="" echo empty>>%o%
if exist t.com echo t.com exists>>%o%
if exist *.bat echo a bat exists>>%o%
if exist nothing.* echo wrong>>%o%
if not exist nothing.txt echo nothing is missing>>%o%
if exist \out\nul echo directory>>%o%
if exist \nodir\nul echo wrong>>%o%
t /E3
if errorlevel 4 echo wrong>>%o%
if errorlevel 3 echo level 3>>%o%
if errorlevel 2 echo level 2>>%o%
if not errorlevel 3 echo wrong>>%o%
t /E200
if errorlevel 200 if not errorlevel 201 echo level 200>>%o%
t /E0
if errorlevel 1 echo wrong>>%o%
if errorlevel 0 echo level 0>>%o%
goto over
echo wrong>>%o%
:over
echo jumped>>%o%
GOTO :Colon and more
echo wrong>>%o%
:COLON
goto longlabel1
:longlabel
echo first eight count>>%o%
goto indented
echo wrong>>%o%
  :indented
for %%a in (x y,z;w) do echo for %%a>>%o%
for %%a in (*.bat) do echo file %%a>>%o%
for %%a in (\*.com) do echo path %%a>>%o%
for %%a in (nothing.*) do echo wrong %%a>>%o%
for %%a in () do echo wrong>>%o%
for %%f in (one two) do if %%f==two echo if in for %%f>>%o%
for %%f in (one two) do call sub %%f
call sub direct
if exist t.com goto skip
echo wrong>>%o%
:skip
for %%f in (a b) do goto infor
echo wrong>>%o%
:infor
echo goto out of for>>%o%
set n=
:loop
set n=%n%x
if not %n%==xxxxx goto loop
echo loop %n%>>%o%
sub last
echo wrong, sub does not come back>>%o%
