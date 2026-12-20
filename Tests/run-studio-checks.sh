#!/bin/bash
set -euo pipefail
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
# Substitute only the UIImage container. Core Image and ImageIO run on macOS.
sed 's/^import UIKit$/import Foundation/' App/Create/EditInput.swift > "$work/EditInput.swift"
swiftc "$work/EditInput.swift" App/Core/Keychain.swift App/Core/HuggingFace.swift App/Core/StarterModel.swift \
    Tests/StudioChecks.swift -o "$work/checks"
"$work/checks"
