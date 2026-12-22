@echo off
setlocal EnableExtensions DisableDelayedExpansion
cd /d "%~dp0" || exit /b 1
set "R="
for %%E in (DEV UAT PROD) do if /i "%~1"=="%%E" set "R=%%E"
if not defined R goto usage
set "ACT="
for %%A in (check install verify demo restore start status switch pods) do if /i "%~2"=="%%A" set "ACT=%%A"
if not defined ACT goto usage
call "config\%R%.cmd"
if not exist "%CFG%" goto bad
if not "%TLS%"=="on" if not "%R%"=="DEV" goto bad
if not "%TLS%"=="on" if "%ACT%"=="restore" goto bad
set "K=kubectl --kubeconfig "%CFG%" --context "%CTX%" -n backend"
set "TMPFILE=%TEMP%\fc-ha-%RANDOM%-%RANDOM%.txt"
%K% config view --minify -o jsonpath="{.clusters[0].cluster.server}" > "%TMPFILE%" || goto bad
set "FOUND="
set /p FOUND=<"%TMPFILE%"
if not "%FOUND%"=="%API%" goto bad
%K% get namespace backend -o jsonpath="{.metadata.uid}" > "%TMPFILE%" || goto bad
set "FOUND="
set /p FOUND=<"%TMPFILE%"
del "%TMPFILE%" >nul
if not "%FOUND%"=="%NSUID%" goto bad
echo Verified %R% %CTX% %API% backend %NSUID%
if "%ACT%"=="check" goto check
if "%ACT%"=="install" goto targetok
%K% get configmap fc-ha-settings -o jsonpath="{.data.REGION}" > "%TMPFILE%" || goto bad
set "FOUND="
set /p FOUND=<"%TMPFILE%"
del "%TMPFILE%" >nul
if not "%FOUND%"=="%R%" goto bad
:targetok
if "%ACT%"=="pods" goto pods
if "%ACT%"=="status" goto status
if "%ACT%"=="verify" goto verify
if "%ACT%"=="demo" if not "%R%"=="DEV" goto bad
if "%ACT%"=="switch" if not "%R%"=="DEV" goto bad
set "YES="
set /p "YES=Type %R%-%ACT% to confirm: "
if not "%YES%"=="%R%-%ACT%" goto bad
goto %ACT%
:check
%K% get nodes || goto bad
%K% get storageclass replace-me-storage-class || goto bad
%K% get sa redis-sa || goto bad
%K% get svc,networkpolicy,pvc,resourcequota || goto bad
%K% create --dry-run=server -f redis-ha.yaml || goto bad
echo Check worker capacity, storage, image access and existing services before installing.
exit /b 0
:install
if "%TLS%"=="on" (
  for %%T in (ca.crt tls.crt tls.key) do if not exist "%KEYDIR%\%%T" goto bad
)
if not exist "%KEYDIR%\admin.txt" goto bad
if not exist "%KEYDIR%\app.txt" goto bad
for %%T in (admin.txt app.txt) do for %%F in ("%KEYDIR%\%%T") do if not "%%~zF"=="64" goto bad
%K% create --dry-run=server -f redis-ha.yaml || goto bad
for %%I in (0 1 2) do (
  call :fresh %%I || goto bad
)
%K% create configmap fc-ha-settings --from-literal=REGION=%R% --from-literal=TLS=%TLS% || goto bad
%K% create configmap fc-ha --from-file=scripts || goto bad
%K% create secret generic fc-ha-auth --from-file=password="%KEYDIR%\admin.txt" || goto bad
%K% create secret generic fc-ha-app --from-file=password="%KEYDIR%\app.txt" || goto bad
if "%TLS%"=="on" (
  %K% create secret generic fc-ha-tls --from-file=ca.crt="%KEYDIR%\ca.crt" --from-file=tls.crt="%KEYDIR%\tls.crt" --from-file=tls.key="%KEYDIR%\tls.key" || goto bad
)
%K% create -f redis-ha.yaml || goto bad
goto pods
:fresh
%K% get pvc data-fc-ha-%1 --ignore-not-found -o name > "%TMPFILE%" || exit /b 1
for %%F in ("%TMPFILE%") do if not "%%~zF"=="0" exit /b 1
del "%TMPFILE%" >nul
exit /b 0
:pods
%K% get pods -l fincore-redis=ha-v1 -o wide || goto bad
%K% get pvc || goto bad
%K% get endpointslices -l kubernetes.io/service-name=redis-service -o wide || goto bad
exit /b 0
:verify
for %%I in (0 1 2) do (
  %K% exec fc-ha-%%I -c redis -- sh /scripts/manage.sh verify || goto bad
)
exit /b 0
:demo
call :verify || goto bad
%K% exec fc-ha-0 -c redis -- sh /scripts/seed.sh empty || goto bad
goto start
:restore
call :verify || goto bad
%K% exec fc-ha-0 -c redis -- sh /scripts/seed.sh restore || goto bad
echo Validate seed summary before running start.
exit /b 0
:start
%K% exec fc-ha-0 -c redis -- sh -c "test -f /data/seeded" || goto bad
for %%I in (0 1 2) do (
  %K% exec fc-ha-%%I -c redis -- sh /scripts/manage.sh release || goto bad
)
%K% wait --for=condition=Ready pod/fc-ha-0 pod/fc-ha-1 pod/fc-ha-2 --timeout=300s || goto bad
echo Wait for Sentinel discovery. Run ha.cmd %R% status before any clients.
exit /b 0
:status
%K% exec fc-ha-0 -c redis -- sh /scripts/manage.sh status || goto bad
exit /b 0
:switch
%K% exec fc-ha-0 -c redis -- sh /scripts/manage.sh switch || goto bad
exit /b 0
:bad
echo STOP. Check target, inputs and preceding errors. Do not retry partial installs blindly.
exit /b 1
:usage
echo ha.cmd DEV check ^| install ^| pods ^| verify ^| demo ^| restore ^| start ^| status ^| switch
exit /b 2
