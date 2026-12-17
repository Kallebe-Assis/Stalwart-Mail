@echo off
REM Envia as alteracoes desta pasta para o GitHub.
REM Uso: push_github.bat              (mensagem automatica com data/hora)
REM      push_github.bat Minha mensagem de commit
chcp 65001 >nul
cd /d "%~dp0"

set "REPO=https://github.com/Kallebe-Assis/Stalwart-Mail.git"

if not exist ".git" (
  echo Iniciando repositorio git...
  git init -b main
  git remote add origin %REPO%
)

git add -A

set "MSG=%*"
if "%MSG%"=="" set "MSG=Atualizacao %date% %time:~0,5%"

git diff --cached --quiet
if errorlevel 1 (
  git commit -m "%MSG%"
) else (
  echo Nada novo para commitar.
)

echo Enviando para %REPO% ...
git push -u origin main
if errorlevel 1 (
  echo.
  echo ERRO no push. Verifique login no GitHub e conexao.
) else (
  echo.
  echo Concluido.
)
pause
