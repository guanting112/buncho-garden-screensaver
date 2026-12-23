# Buncho Garden

[![Build](https://github.com/guanting112/buncho-garden-screensaver/actions/workflows/build.yml/badge.svg?branch=main)](https://github.com/guanting112/buncho-garden-screensaver/actions/workflows/build.yml)
[![Swift lint](https://github.com/guanting112/buncho-garden-screensaver/actions/workflows/lint.yml/badge.svg?branch=main)](https://github.com/guanting112/buncho-garden-screensaver/actions/workflows/lint.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue)](LICENSE)
[![macOS 14 or later on Apple silicon](https://img.shields.io/badge/macOS-14%2B%20on%20Apple%20silicon-black?logo=apple)](#requirements)
[![Written in Swift and Metal](https://img.shields.io/badge/Swift%20%2B%20Metal-F05138?logo=swift&logoColor=white)](#how-it-works)

A realistic macOS screen saver in which four Java sparrows wander around a Japanese garden. Written in Swift and Metal.

*Buncho* is the Japanese name of the Java sparrow, a small finch that is a popular pet in Japan and Taiwan.

## Why

I like Java Sparrows, but my family and friends don't think I should keep pets, so I made this application, to keep birds, I used Claude Opus 5.6 to write the code.

![Buncho Garden, a macOS screen saver with four Java sparrows](docs/social-cover.jpg)

| ![Four Java sparrows on a stepping stone in the moss garden](docs/moss.jpg) | ![The birds on the raked gravel of the dry garden](docs/sand.jpg) |
|---|---|
| ![The birds on the rim of the stone water basin](docs/water.jpg) | ![Close-up of the four birds huddled together on the basin](docs/closeup.jpg) |

![Twelve seconds of the screen saver: the birds preen, peck, sing, hop and drink in the three gardens](docs/gardens.avif)

## The gardens

Three gardens take turns, about a minute and a half each.

| Garden | Season | What is in it |
|---|---|---|
| Moss garden | Autumn | Stepping stones, a stone lantern, a bamboo fence, red maples and a falling leaf now and then |
| Dry garden | Spring | Raked gravel, standing stones, an earthen wall, cherry blossom and drifting petals |
| Water basin | Early summer | A stone basin fed by a dripping bamboo spout, a bamboo grove and green maples; the birds come here to drink and bathe |

## The birds

| Variety | Looks | Character |
|---|---|---|
| Silver | Silver grey with a darker head and tail, white cheeks | Likes to sing, performs the courtship dance |
| White | Snow white all over | Tidy, preens a lot |
| Sakura | Black head, white cheeks, grey back, wine-pink belly, a few white feathers on the breast and forehead | Lively, always hopping and pecking, dances too |
| Cream | Beige head and tail, pale cream body, red eyes | Fond of naps |

They hop, look around, preen, stretch, peck, shake their feathers, wipe their bills on the stone, sing, dance, preen each other, drink, bathe and doze. When one of them settles down for a nap, the others often come over and huddle up in a row. In the water basin one of them soon hops in for a bath: it ducks its head, splashes with its wings, shakes itself dry on the rim and stays damp for a while. What happens next depends on each bird's character and mood, so no two sessions are the same.

## Requirements

- A Mac with Apple silicon
- macOS 14 or later (developed and tested on macOS 27 with an M2 Pro; older versions are untested)

## Install

Run this in Terminal:

```sh
cd "$(mktemp -d)"
curl -fLO https://github.com/guanting112/buncho-garden-screensaver/releases/latest/download/BunchoGarden.saver.zip
ditto -x -k BunchoGarden.saver.zip .
open BunchoGarden.saver
```

System Settings opens and asks for whom to install the screen saver. Then select it:

- **macOS 26 and later:** System Settings → Wallpaper → Screen Saver… → Other
- **macOS 14 and 15:** System Settings → Screen Saver → Other

It is listed as **Buncho Garden**.

The **Options…** button lets you choose between 60 fps and 30 fps. At 30 fps the GPU has about half as much to do.

Quit System Settings before you install a newer version, otherwise macOS may keep using the old one. If it still does, log out and back in.

To uninstall, delete `~/Library/Screen Savers/BunchoGarden.saver`.

### Download with a browser

The same file is on the [releases page](https://github.com/guanting112/buncho-garden-screensaver/releases/latest). It is signed ad hoc and not notarized by Apple, so macOS blocks a copy that a browser downloaded until you click **Open Anyway** under System Settings → Privacy & Security. The commands above avoid this step, because `curl` does not mark files as downloaded from the internet.

### Build it yourself

You need the Xcode Command Line Tools (`xcode-select --install`); Xcode itself is not necessary.

```sh
git clone https://github.com/guanting112/buncho-garden-screensaver.git
cd buncho-garden-screensaver
./build.sh
open build/BunchoGarden.saver
```

### Try it without installing

A preview app plays the screen saver in a window. `./build.sh` creates it as `build/Buncho Garden Preview.app`, and the releases page has it as `BunchoGardenPreview.app.zip`.

| Key | Action |
|---|---|
| Space | Next garden |
| R | Switch between 30 and 60 fps |
| F | Full screen |
| I | Show GPU time and frame rate |
| Q or Esc | Quit |

### Good to know

- The first start after installing can stay black for a few seconds while macOS checks the new bundle.
- Since macOS 26, some third-party screen savers have been reported to stay black on a second display.

## How it works

- **Gardens** are rendered ahead of time by a path tracer that uses Metal ray tracing. Moss, gravel and bamboo leaves are real geometry. Skylight and sunlight are stored as separate layers together with depth, terrain and the shade of the canopy, so sunlight, tree shadows, haze and depth of field are still computed live.
- **Birds** are drawn in real time. Each one has about 24,000 individual feathers that catch the light, fluff up and shake. All four varieties share one skeleton and one set of feathers; a shader works out the markings from the position of each feather. A behavior system drives posture, gait and gaze, places the feet on the actual ground and steers the birds around each other.
- **Water** is a live simulation of the wave equation. Falling drops and drinking or bathing birds make ripples, and wet feathers turn darker, shiny and stringy until they dry.
- **GPU load** is kept in check by adjusting the internal resolution, with one budget shared by all displays. Whatever you choose, the frame rate drops to 30 fps in Low Power Mode, when the machine is hot, or when the GPU stays overloaded.

Measured on an M2 Pro with a 16-core GPU:

| Displays | Frame rate | GPU load |
|---|---|---|
| One 5K display | 60 fps | about 50% |
| One 5K display | 30 fps | about 27% |
| 5K display and built-in display | 60 fps | about 80% |

## Development

```sh
./build.sh              # screen saver and preview app
./build.sh snapshot     # renders pictures without a window
./build.sh hosttest     # loads the .saver the way the system does, reports frame rate and memory
./build.sh lint         # layout, common mistakes and compiler warnings (needs SwiftLint)
./build.sh shaders      # compiles the shaders for every Apple GPU (needs the Metal Toolchain of Xcode)

# a picture of the silver bird drinking (act0 = white, act1 = silver, act2 = sakura, act3 = cream)
./build/snapshot --shot water --t 10 --act1 drink --out /tmp/water.png

# the white bird takes a bath
./build/snapshot --shot water --seed 6 --t 59 --out /tmp/bath.png

# what the birds do in 200 seconds, and whether they ever bump into each other
./build/snapshot --shot moss --stats 200

# all displays for 12 seconds
./build/hosttest build/BunchoGarden.saver --screens all --seconds 12

# repeated sessions that macOS never shuts down properly
./build/hosttest build/BunchoGarden.saver --size 960x540 --cycles 4 --pile
```

The shaders are compiled on the user's machine, and a shader that works on one chip can fail on another. So run `./build.sh shaders` after changing them; a new shader function also has to be added to `Support/pipelines.mtlp-json`.

GitHub Actions lints and builds every change of the code on `main`, compiles the shaders for every Apple GPU and attaches the screen saver and the preview app to the run (see `.github/workflows`). A tag such as `v1.0` also publishes them as a release; it has to match the version in `Support/*.plist`.

The finished gardens are in `Assets/`. They only have to be rendered again after changing a scene, which takes 10 to 20 minutes per garden on an M2 Pro:

```sh
./build.sh baker
./build/baker preview --shot moss --w 1120 --spp 8 --out /tmp/moss.png          # quick look
./build/baker bake    --shot moss --w 3840 --spp 128 --out Assets/moss.plate    # moss, sand or water
```

```
Assets/           Pre-rendered gardens
Shaders/          Metal shaders (PathTracer is only used by the baker)
Sources/Baker     Garden scenes and path tracer
Sources/Bird      Shape, feathers, skeleton and varieties of the birds
Sources/Runtime   Real-time rendering, behavior, terrain, water
Sources/Saver     Entry point of the screen saver
Sources/Shared    Math and file formats
Sources/Tools     Preview app and test tools
Support/          Property lists and thumbnails
```

## License

[MIT](LICENSE)
