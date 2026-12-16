#!/bin/zsh
# Build and run the tests with every warning treated as an error (Swift 6 strict concurrency).
#
# The Command Line Tools keep Swift Testing in a folder SwiftPM does not search, so a plain
# `swift test` builds but finds no tests. The flags below point the compiler, the linker and
# the test runner at it. Extra arguments go to `swift test`, for example `--filter Contract`.
set -euo pipefail
cd "${0:A:h}/.."
dev=/Library/Developer/CommandLineTools/Library/Developer
testing=(-Xswiftc -F -Xswiftc $dev/Frameworks
         -Xlinker -rpath -Xlinker $dev/Frameworks -Xlinker -rpath -Xlinker $dev/usr/lib)
swift build -Xswiftc -warnings-as-errors
swift build --build-tests -Xswiftc -warnings-as-errors $testing
swift test --skip-build $testing "$@"
