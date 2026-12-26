# OldChat

An unofficial Character.AI client for old iPhones (iOS 6 to 10, armv7).
It talks to Character.AI directly: no proxy and no computer needed.

> Not affiliated with or endorsed by Character.AI. It relies on undocumented
> endpoints that can change or break at any time, and using it may get your
> account restricted. Character.AI's own rules, including age limits, still apply.
> Use it at your own risk.

## Features
- Recent chats, a For You tab, discover lists and character search
- Character pictures (WebP is decoded with libwebp)
- `*actions*`, `**bold**`, `_italic_`, `` `code` `` and `~~strike~~`
- Old-school look, drawn entirely in code

Not supported: voice, images inside messages, creating characters.

## Install (jailbroken device)
Open `OldChat.deb` with Filza, or install `OldChat.ipa` with AppSync Unified.

## Your token
The app asks for your Character.AI token. In a desktop browser, signed in on
character.ai: developer tools > Network > a **GET** request to
`plus.character.ai` > request headers > `Authorization: Token ...`

**The token gives access to your account. Never share it, and never put it in an
issue, a screenshot or a commit.** It is stored unencrypted in the app's
preferences on the device.

## Build (Linux)
You need the toolchain from
[L1ghtmann/llvm-project](https://github.com/L1ghtmann/llvm-project/releases),
`iPhoneOS9.3.sdk` from [theos/sdks](https://github.com/theos/sdks),
[ldid](https://github.com/ProcursusTeam/ldid), `zip` and `dpkg-deb`.

    python3 build.py path/to/toolchain/bin path/to/iPhoneOS9.3.sdk path/to/ldid

The script adds a missing `liblaunch.tbd` stub to the SDK.

Tests (any PC):

    gcc -I. tests/test_md.c md.c -o /tmp/md && /tmp/md
    gcc -I. tests/test_ws.c ws.c -o /tmp/ws && /tmp/ws

## Credits and license
MIT, see `LICENSE`. Image decoding by
[libwebp](https://github.com/webmproject/libwebp) 1.5.0 (BSD license, see
`third_party/libwebp/COPYING` and `PATENTS`).
