#!/usr/bin/env python3
"""Patch a decompiled (apktool) Slideshow APK so the left drawer can never open.

The left drawer is Slideshow's way out to Android settings and other apps. Since 4.13 the app is
obfuscated, but two things kept their names and are what this patch hooks:

- DisplayHelperImpl.initializeViews(): right after the DrawerLayout is stored in its (renamed) field,
  call setDrawerLockMode(LOCK_MODE_LOCKED_CLOSED, GravityCompat.START) so a swipe from the left does nothing.
- DisplayHelperImpl.toggleLeftDrawer(): make it return at once. Locking only stops swipes; this method is
  also reached by a long press on the screen (TouchListener.onLongClick), the menu/enter keys and the API.

The right drawer (playback controls) is untouched. Usage: patch_slideshow.py <apktool output dir>
"""
import re
import sys
from pathlib import Path

MARK = '# frameo patch'


def patch(smali: Path) -> None:
    t = smali.read_text()
    if MARK in t:
        sys.exit(f'{smali} is already patched')

    # 1. lock the drawer where initializeViews stores it; use two fresh registers so nothing live is clobbered
    m = re.search(r'(\.method public initializeViews\(\)V\n\s+\.locals (\d+)\n)(.*?)(\.end method)', t, re.S)
    if not m:
        sys.exit('initializeViews() not found')
    locals_, body = int(m[2]), m[3]
    if locals_ + 1 > 15:  # const/4 and invoke-virtual {..} need registers below 16
        sys.exit(f'initializeViews has {locals_} locals; no 4-bit registers free')
    store = re.search(r'\n(\s+)iput-object (v\d+), p0, (L[^;]+/DisplayHelperImpl;->\w+:Landroidx/drawerlayout/widget/DrawerLayout;)\n', body)
    if not store:
        sys.exit('DrawerLayout field store not found in initializeViews()')
    ind, reg = store[1], store[2]
    a, b = f'v{locals_}', f'v{locals_ + 1}'
    lock = (f'\n{ind}{MARK}: lock the left drawer closed against swipes\n'
            f'{ind}const/4 {a}, 0x1\n'
            f'{ind}const v{locals_ + 1}, 0x800003\n'
            f'{ind}invoke-virtual {{{reg}, {a}, {b}}}, Landroidx/drawerlayout/widget/DrawerLayout;->setDrawerLockMode(II)V\n')
    body = body.replace(store[0], store[0] + lock, 1)
    head = m[1].replace(f'.locals {locals_}', f'.locals {locals_ + 2}')
    t = t[:m.start()] + head + body + m[4] + t[m.end():]

    # 2. toggleLeftDrawer() becomes a no-op
    t, n = re.subn(r'(\.method public toggleLeftDrawer\(\)V\n\s+\.locals \d+\n)',
                   rf'\1\n    {MARK}: never open the left drawer (long press, menu/enter key, API)\n    return-void\n', t)
    if n != 1:
        sys.exit('toggleLeftDrawer() not found')
    smali.write_text(t)


def main() -> None:
    root = Path(sys.argv[1])
    hits = list(root.glob('smali*/sk/mimac/slideshow/display/DisplayHelperImpl.smali'))
    if len(hits) != 1:
        sys.exit(f'expected one DisplayHelperImpl.smali, found {len(hits)}')
    patch(hits[0])
    print(f'patched {hits[0].relative_to(root)}')


if __name__ == '__main__':
    main()
