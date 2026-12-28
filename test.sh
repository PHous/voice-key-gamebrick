#!/bin/sh
set -eu
cd "$(dirname "$0")"
mkdir -p .build
swiftc -swift-version 5 Control.swift Devices/*.swift ControlTest.swift -o .build/control-test
.build/control-test
sh build.sh
swiftc -swift-version 5 Installation.swift InstallationTest.swift -o .build/install-test
.build/install-test ".build/Voice Key GameBrick.app"
