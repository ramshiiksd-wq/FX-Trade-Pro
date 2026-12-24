set -e
W="$(cd "$(dirname "$0")" && pwd)"; cd "${WORK:-/home/claude/wasm}"
rm -rf src; python3 $W/build_core.py src
B=/opt/wasmsdk/swift-6.2.3-RELEASE_wasm.artifactbundle/swift-6.2.3-RELEASE_wasm/wasm32-unknown-wasip1
/opt/swift62/usr/bin/clang -target wasm32-unknown-wasip1 --sysroot=$B/WASI.sdk -O2 -c $W/jobs.c -o jobs.o
/opt/swift62/usr/bin/swiftc -target wasm32-unknown-wasip1 -sdk $B/WASI.sdk -resource-dir $B/swift.xctoolchain/usr/lib/swift_static -static-stdlib -swift-version 5 ${OPT:--O} -wmo -enable-experimental-feature Extern -parse-as-library -suppress-warnings -module-name FXCore \
 -Xclang-linker -mexec-model=reactor -Xlinker --export=fx_alloc -Xlinker --export=fx_call -Xlinker --export=_initialize -Xlinker --strip-all -Xlinker --gc-sections -Xlinker -z -Xlinker stack-size=4194304 \
 -o core.wasm src/*.swift $W/Platform.swift $W/UI.swift $W/Host.swift $W/AgainstTab.swift jobs.o -lFoundationXML -l_CFXMLInterface -lxml2 2>&1 | grep -vE "warning" | head -${1:-40}
ls -la core.wasm; gzip -9 -k -f core.wasm; ls -la core.wasm.gz
