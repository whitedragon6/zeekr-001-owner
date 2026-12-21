#!/bin/zsh -f
umask 077
cd "${0:A:h}" || exit 1
result=1
found=0
for interpreter in /opt/homebrew/bin/python3 /usr/local/bin/python3 /Library/Frameworks/Python.framework/Versions/Current/bin/python3 \
    /opt/homebrew/opt/python@3.1[1-4]/bin/python3.1[1-4](N) /usr/local/opt/python@3.1[1-4]/bin/python3.1[1-4](N); do
    [[ -x "$interpreter" ]] || continue
    if "$interpreter" -I -B -c 'import sys; sys.exit(sys.version_info < (3, 11))' 2>/dev/null; then
        found=1
        "$interpreter" -I -B ./manage.py
        result=$?
        break
    fi
done
if (( ! found )); then
    print '请安装 Python 3.11 或更新版本，可使用 Homebrew 的 Python 3.14。'
fi
read -r '?按回车键关闭。'
exit "$result"
