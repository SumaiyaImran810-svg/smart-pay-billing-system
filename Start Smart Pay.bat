
@echo off
cd /d "C:\Users\User\Desktop\coalp"
start "" /min cmd /c "node server.js"
timeout /t 3 /nobreak >nul
start "" "http://localhost:3000/index.html"
