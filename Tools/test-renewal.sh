#!/bin/bash
# The workflow tests use fake device responses. Signature checks use a local app and a disposable copy.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
compiler=(swiftc -swift-version 5 -target "$(uname -m)-apple-macos14.0" -module-cache-path "$PWD/.build/Modules")
"${compiler[@]}" Tools/Renewal/{Workflow,Signature}.swift Tests/RenewalWorkflow.swift -o .build/CheckRenewWorkflow
.build/CheckRenewWorkflow
"${compiler[@]}" Tools/Renewal/Signature.swift Tests/RenewalSignature.swift -o .build/CheckRenewSignature
.build/CheckRenewSignature
"${compiler[@]}" -D TESTING Tools/Renewal/*.swift Tests/RenewalWindow.swift -o .build/CheckRenewUI
.build/CheckRenewUI
