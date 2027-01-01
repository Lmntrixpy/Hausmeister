# Third-party notices

Hausmeister itself is licensed under the [PolyForm Noncommercial License 1.0.0](LICENSE). That license
does not apply to the third-party material listed here, which stays under its own terms.

## Code included in this repository

### bcrypt_pbkdf and Blowfish (OpenBSD)

`Packages/HausmeisterKit/Sources/CBcryptPBKDF/`

- `bcrypt_pbkdf.c`: Copyright (c) 2013 Ted Unangst, ISC license
- `blf.c`, `blf.h`: Copyright 1997 Niels Provos, 4-clause BSD license

The full license texts are at the top of the files. This product includes software developed by Niels Provos.

## Ported logic

Parts of the Swift code reimplement the behaviour of the following projects, for example layout rules, dashboard
strategies and energy calculations.

| Project | License | Used for |
|---|---|---|
| [Home Assistant Frontend](https://github.com/home-assistant/frontend) | [Apache 2.0](licenses/Apache-2.0.txt) | Layout engine, strategies, card sizes and features, energy, themes, texts |
| [Home Assistant for Apple Platforms](https://github.com/home-assistant/iOS) | [Apache 2.0](licenses/Apache-2.0.txt) | Model for the widgets, Shortcuts, mobile app integration, NFC tags, beacons, focus sensors, kiosk commands and WebRTC audio output |
| [Mushroom](https://github.com/piitaya/lovelace-mushroom) | [Apache 2.0](licenses/Apache-2.0.txt) | Sizes and control logic of the Mushroom cards |
| [Bubble Card](https://github.com/Clooos/Bubble-Card) | MIT, see below | Sizes, slider and pop-up logic of the Bubble cards |

The logic was rewritten in Swift and changed for native use.

<details>
<summary>Bubble Card license (MIT)</summary>

```
MIT License

Copyright (c) 2023 Cloos

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

</details>

## Swift packages

These libraries are not part of the repository. Swift Package Manager downloads them during the build. WebRTC plays live
cameras; the others are used by the SSH shell.

| Library | License |
|---|---|
| [WebRTC](https://webrtc.org), built by [stasel/WebRTC](https://github.com/stasel/WebRTC) | BSD 3-Clause |
| [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm) | MIT |
| [Citadel](https://github.com/orlandos-nl/Citadel) | MIT |
| [BigInt](https://github.com/attaswift/BigInt) | MIT |
| [SwiftNIO](https://github.com/apple/swift-nio) | Apache 2.0 |
| [SwiftNIO SSH (fork)](https://github.com/Joannis/swift-nio-ssh) | Apache 2.0 |
| [Swift Crypto](https://github.com/apple/swift-crypto) | Apache 2.0 |
| [Swift ASN.1](https://github.com/apple/swift-asn1) | Apache 2.0 |
| [Swift Atomics](https://github.com/apple/swift-atomics) | Apache 2.0 |
| [Swift Collections](https://github.com/apple/swift-collections) | Apache 2.0 |
| [Swift Log](https://github.com/apple/swift-log) | Apache 2.0 |
| [Swift System](https://github.com/apple/swift-system) | Apache 2.0 |
| [Swift Argument Parser](https://github.com/apple/swift-argument-parser) | Apache 2.0 |

<details>
<summary>WebRTC license (BSD 3-Clause)</summary>

```
Copyright (c) 2011, The WebRTC project authors. All rights reserved.

Redistribution and use in source and binary forms, with or without
modification, are permitted provided that the following conditions are
met:

  * Redistributions of source code must retain the above copyright
    notice, this list of conditions and the following disclaimer.

  * Redistributions in binary form must reproduce the above copyright
    notice, this list of conditions and the following disclaimer in
    the documentation and/or other materials provided with the
    distribution.

  * Neither the name of Google nor the names of its contributors may
    be used to endorse or promote products derived from this software
    without specific prior written permission.

THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS
"AS IS" AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT
LIMITED TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR
A PARTICULAR PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT
HOLDER OR CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL,
SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT
LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE,
DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY
THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
(INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
```

</details>

The Python packages used by the push server are listed in
[`PushServer/requirements.txt`](PushServer/requirements.txt).

## Trademarks

“Home Assistant” is a trademark of the Open Home Foundation. Hausmeister is not affiliated with it. All other names
belong to their respective owners.
