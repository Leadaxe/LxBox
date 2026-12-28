#!/usr/bin/env python3
"""Обратные вызовы ядра в готовой сборке не слиты с посторонним кодом.

R8 сливает лямбды одинаковой формы. Обработчики вызовов libbox оказывались в
одном методе на тысячи инструкций с кодом приложения, и на Android 8 JIT
собирал его с ошибкой: владелец соединения становился неизвестен, соединения
шли по правилу Unknown traffic (2.27.0–2.27.3). Правила — в
app/android/app/proguard-libbox.pro; здесь проверяется, что они подействовали.

    check-core-callbacks.py ФАЙЛ.apk|ФАЙЛ.aab [--forwarder]

--forwarder: общего переходника на обработчики тоже нет.
"""
import glob
import os
import re
import shutil
import subprocess
import sys
import tempfile
import zipfile

LIBBOX = 'Lio/nekohasekai/libbox/'
# Обработчик моста: (приёмник, номер метода, буфер) → байты.
HANDLER = re.compile(
    r'invoke-static.*?(L[\w/$-]+;)\.([\w$<>-]+):\((L[\w/$-]+;)ILjava/nio/ByteBuffer;\)\[B')
OWNER = LIBBOX + 'PlatformInterface;.findConnectionOwner:'


def dexdump():
    found = shutil.which('dexdump')
    if found:
        return found
    for var in ('ANDROID_HOME', 'ANDROID_SDK_ROOT'):
        tools = sorted(glob.glob(os.path.join(
            os.environ.get(var) or '/nonexistent', 'build-tools', '*', 'dexdump')))
        if tools:
            return tools[-1]
    sys.exit('dexdump не найден: нужен Android SDK build-tools')


def methods(tool, dex):
    """(класс, метод, размер, строки с вызовами) по порядку."""
    cls = name = None
    size, calls = 0, []
    out = subprocess.Popen([tool, '-d', dex], stdout=subprocess.PIPE,
                           text=True, errors='replace')
    for line in out.stdout:
        if m := re.search(r"Class descriptor\s+: '(.*)'", line):
            if size:
                yield cls, name, size, calls
            cls, name, size, calls = m[1], None, 0, []
        elif m := re.match(r"\s+name\s+: '(.*)'", line):
            if size:
                yield cls, name, size, calls
            name, size, calls = m[1], 0, []
        elif m := re.match(r'\s+insns size\s+: (\d+)', line):
            size = int(m[1])
        elif 'invoke-' in line:
            calls.append(line)
    if size:
        yield cls, name, size, calls
    if out.wait() != 0:
        sys.exit(f'dexdump не прочитал {dex}')


def main():
    args = [a for a in sys.argv[1:] if not a.startswith('--')]
    if len(args) != 1:
        sys.exit(__doc__)
    forwarder = '--forwarder' in sys.argv
    tool = dexdump()
    owners, shared, handlers = [], [], 0
    with tempfile.TemporaryDirectory() as tmp:
        with zipfile.ZipFile(args[0]) as z:
            names = [n for n in z.namelist() if n.endswith('.dex')]
            for i, n in enumerate(names):
                path = os.path.join(tmp, f'{i}.dex')
                with open(path, 'wb') as f:
                    f.write(z.read(n))
                for cls, name, size, calls in methods(tool, path):
                    if any(OWNER in c for c in calls):
                        owners.append((cls, name, size))
                    to = {m[3] for c in calls if (m := HANDLER.search(c))}
                    handlers += len(to)
                    if len(to) > 1:
                        shared.append((cls, name, size, len(to)))
    bad = []
    if not owners:
        bad.append('вызова PlatformInterface.findConnectionOwner нет: '
                   'R8 переименовал классы libbox (правила не подействовали) '
                   'или мост изменился')
    for cls, name, size in owners:
        print(f'разбор вызовов ядра: {cls}{name}, {size} единиц')
        if not cls.startswith(LIBBOX):
            bad.append(f'обработчик вызовов ядра слит с кодом приложения: '
                       f'{cls}{name}, {size} единиц')
    for cls, name, size, n in shared:
        print(f'общий переходник: {cls}{name}, {size} единиц, обработчиков {n}')
    if forwarder:
        if not handlers:
            bad.append('обработчики моста не найдены: проверку надо обновить')
        bad += [f'общий переходник на {n} обработчиков: {cls}{name}'
                for cls, name, _, n in shared]
    for b in bad:
        print(f'::error::{b}')
    sys.exit(1 if bad else 0)


main()
