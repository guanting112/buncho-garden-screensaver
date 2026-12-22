#!/bin/zsh
# Builds the tools and the screen saver without Xcode (the Command Line Tools are enough).
#   ./build.sh            screen saver and preview app
#   ./build.sh saver | preview | baker | snapshot | birdlab | hosttest
set -e
cd "$(dirname "$0")"
mkdir -p build/obj
TARGET=arm64-apple-macosx14.0
FLAGS=(-O -wmo -swift-version 5 -target $TARGET -framework Metal -framework MetalKit -framework QuartzCore -framework AppKit -framework ImageIO -framework CoreGraphics)
SHARED=(Sources/Shared/*.swift); BIRD=(Sources/Bird/*.swift); RUNTIME=(Sources/Runtime/*.swift)

# copies what the runtime needs: shaders are compiled on the user's machine, plates are the baked gardens
resources() {
  mkdir -p "$1/Shaders" "$1/Plates"
  cp Shaders/{Common,Bird,Water,Garden,Fx}.metal "$1/Shaders/"
  local p=(Assets/*.plate(N)); [[ ${#p} -gt 0 ]] || { echo "Assets/ holds no baked garden; run: ./build.sh baker && ./build/baker bake --shot moss" >&2; exit 1; }
  cp $p "$1/Plates/"
}
# the test tools read shaders and gardens in place
links()    { rm -rf build/res; mkdir -p build/res; ln -s ../../Shaders build/res/Shaders; ln -s ../../Assets build/res/Plates }
baker()    { swiftc $FLAGS -Ounchecked -module-name Baker $SHARED Sources/Baker/*.swift -o build/baker }
birdlab()  { swiftc $FLAGS -parse-as-library -module-name BirdLab $SHARED $BIRD Sources/Runtime/GPUTypes.swift Sources/Runtime/BirdRenderer.swift Sources/Tools/birdlab.swift -o build/birdlab }
snapshot() { links; swiftc $FLAGS -parse-as-library -module-name Snapshot $SHARED $BIRD $RUNTIME Sources/Tools/snapshot.swift -o build/snapshot }
hosttest() { swiftc $FLAGS -framework ScreenSaver -parse-as-library -module-name HostTest Sources/Shared/ImageX.swift Sources/Tools/hosttest.swift -o build/hosttest }
preview() {
  local A="build/Buncho Garden Preview.app/Contents"; rm -rf "build/Buncho Garden Preview.app"; mkdir -p "$A/MacOS"
  swiftc $FLAGS -parse-as-library -module-name BunchoPreview $SHARED $BIRD $RUNTIME Sources/Tools/preview.swift -o "$A/MacOS/BunchoPreview"
  cp Support/Preview-Info.plist "$A/Info.plist"; resources "$A/Resources"
  codesign --force --sign - "build/Buncho Garden Preview.app"
}
saver() {
  # objects are linked as a loadable bundle, which is what the screen saver host expects
  local B=build/BunchoGarden.saver/Contents SDK=$(xcrun --show-sdk-path); rm -rf build/BunchoGarden.saver; mkdir -p $B/MacOS
  swiftc -O -wmo -swift-version 5 -target $TARGET -parse-as-library -module-name BunchoGarden -emit-object $SHARED $BIRD $RUNTIME Sources/Saver/*.swift -o build/obj/BunchoGarden.o
  clang -bundle -target $TARGET -isysroot $SDK -L$SDK/usr/lib/swift -L/usr/lib/swift build/obj/BunchoGarden.o -framework Foundation -framework AppKit -framework ScreenSaver -framework Metal -framework QuartzCore -framework ImageIO -framework CoreGraphics -o $B/MacOS/BunchoGarden
  cp Support/Saver-Info.plist $B/Info.plist; resources $B/Resources
  for t in Support/thumbnail*.png(N); do cp $t $B/Resources/; done
  codesign --force --sign - build/BunchoGarden.saver
}
case "${1:-all}" in
  all) saver; preview ;;
  baker|birdlab|snapshot|hosttest|preview|saver) $1 ;;
  *) echo "unknown target: $1" >&2; exit 1 ;;
esac
