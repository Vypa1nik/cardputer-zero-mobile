# Third-party notices

## ZeroDesk (including the app icon)

This independent client is not an official product of M5Stack or the ZeroDesk authors. Both builds use the light Cardputer artwork from [ZeroDesk](https://github.com/richardhxwang/ZeroDesk) for the launcher icon. See the [source artwork](https://github.com/richardhxwang/ZeroDesk/blob/v0.4.3/design/icon-gen/cardputer-light.png) and the [project license](https://github.com/richardhxwang/ZeroDesk/blob/v0.4.3/LICENSE). The server and web desktop are not distributed here.

MIT License

Copyright (c) 2026 ZeroDesk authors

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

## SwiftTerm 1.21.0 (iOS terminal)

[SwiftTerm source and license](https://github.com/migueldeicaza/SwiftTerm/blob/222bb3b8dfeeb64ebc37873f5564e5fd241fcbb5/LICENSE)

MIT License

Copyright (c) 2019-2026 Miguel de Icaza (https://github.com/migueldeicaza)
Copyright (c) 2017-2019, The xterm.js authors (https://github.com/xtermjs/xterm.js)
Copyright (c) 2014-2016, SourceLair Private Company (https://www.sourcelair.com)
Copyright (c) 2012-2013, Christopher Jeffrey (https://github.com/chjj/)

Permission is hereby granted, free of charge, to any person obtaining
a copy of this software and associated documentation files (the
"Software"), to deal in the Software without restriction, including
without limitation the rights to use, copy, modify, merge, publish,
distribute, sublicense, and/or sell copies of the Software, and to
permit persons to whom the Software is furnished to do so, subject to
the following conditions:

The above copyright notice and this permission notice shall be
included in all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND,
EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF
MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND
NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE
LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION
OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION
WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.

## Android runtime dependencies

The [Android app](android/app/build.gradle.kts) resolves the following library families under the [Apache License 2.0](licenses/Apache-2.0.txt):

- [AndroidX](https://github.com/androidx/androidx), including Jetpack Compose, Material components and icons, Activity and Lifecycle.
- [Kotlin](https://github.com/JetBrains/kotlin), [kotlinx.coroutines](https://github.com/Kotlin/kotlinx.coroutines) and [JetBrains annotations](https://github.com/JetBrains/java-annotations).
- [OkHttp](https://github.com/square/okhttp) 4.12.0 and [Okio](https://github.com/square/okio) 3.6.0 (Square).
- [Guava ListenableFuture](https://github.com/google/guava) and [JSpecify](https://github.com/jspecify/jspecify).

OkHttp also includes a compiled [Public Suffix List](https://publicsuffix.org/list/public_suffix_list.dat), under the [Mozilla Public License 2.0](licenses/MPL-2.0.txt). Keep its [notice](https://github.com/square/okhttp/blob/parent-4.12.0/okhttp/src/main/resources/okhttp3/internal/publicsuffix/NOTICE) with the data.

## Build and test tools

- The checked-in [Gradle wrapper](https://github.com/gradle/gradle) is Apache-2.0. See the [Gradle distribution notice](licenses/Gradle-NOTICE.txt). The full distribution and the Android and Kotlin build plugins are downloaded separately.
- SwiftTerm’s `termcast` tool depends on [Swift Argument Parser 1.8.2](https://github.com/apple/swift-argument-parser/blob/6a52f3251125d74daf04fcbd5e6f08a75d074382/LICENSE.txt) (Apache-2.0 with Runtime Library Exception). It is resolved by SwiftPM, not linked by the SwiftTerm library target.
- Android JVM tests additionally use [JUnit 4](https://github.com/junit-team/junit4) (EPL-1.0), [Hamcrest Core](https://github.com/hamcrest/JavaHamcrest) (BSD), [JSON-java](https://github.com/stleary/JSON-java) (public domain) and kotlinx.coroutines-test (Apache-2.0). They are not app dependencies.

When distributing a binary, include the project license and applicable notices and license texts with it. Building an unsigned app alone does not provide all these documents to recipients.
