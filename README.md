# kha_slug

GPU vector text rendering for [Kha](https://github.com/Kode/Kha) using Eric Lengyel's [Slug algorithm](https://github.com/EricLengyel/Slug).
Glyph outlines are cached on first use and reused at any size.
Text can have an outline, a drop shadow, a linear gradient and a 2D transform.

## Installation

```
haxelib git kha_slug https://github.com/khmkit/kha_slug
```

Add to `khafile.js`:
```js
const slugPath = project.addLibrary('kha_slug');
project.addShaders(slugPath + '/Shaders');
```

Or clone this repository into `Libraries/kha_slug` and add this line:
```js
await project.addProject('Libraries/kha_slug');
```

WebGL and Android/Linux OpenGL targets require a `--shaderversion 300` flag for khamake.

## Drawing text

```haxe
import kha.Assets;
import kha.System;

class Main {
  static function main() {
    System.start({width: 800, height: 600}, _ -> {
      Assets.loadEverything(() -> {
        final font = new SlugFont(Assets.fonts.Karla_Regular);
        System.notifyOnFrames(frames -> {
          final fb = frames[0];
          final g2 = fb.g2;
          g2.begin();
          g2.fontSize = 48;
          // uses g2.fontSize and g2.color
          font.drawText(g2, "Hello, Kha!", 32, 24);
          font.drawText(g2, "Outline", 32, 96, {
            // sets size and color in inlined config
            color: Yellow,
            size: 40,
            strokeWidthEm: 0.04, // 4% of the font size
            strokeColor: Red
          });
          g2.end();
        });
      });
    });
  }
}
```

Create the font once after loading assets. Pass `g2` to `font.drawText` between `g2.begin()` and `g2.end()`.

Use `font.measureText(text, size)` for the advance width and `font.lineHeight(size)` for line spacing.

Call `font.destroy()` when you no longer need the font.

### Graphics4

When drawing with Graphics4, flush the shared batch manually:

```haxe
final g = fb.g4;
g.begin();
g.clear(Black);
font.drawText(g, "Hello, Kha!", 32, 24, {
  // font size is required for g4
  size: 48
});
font.drawText(g, "Outline", 32, 96, 48, Yellow, {
  strokeWidthEm: 0.04,
  strokeColor: Red
});
SlugFont.flushBatch(g);
g.end();
```

The default projection uses the window size. For a custom viewport, set `SlugFont.batchProjection`, `SlugFont.batchWidth` and `SlugFont.batchHeight` before drawing.

## Run the demo

```sh
cd Test
node path/to/Kha/make.js html5 --shaderversion 300 --watch --server --port 4200
```

Or open this repo in VScode and launch `HTML5-watch`.

And open http://localhost:4200.

## License

- [MIT License](LICENSE).
- The GLSL shaders are based on the [Slug reference shaders](https://github.com/EricLengyel/Slug), copyright 2017 Eric Lengyel.
- The demo includes Karla Regular and a subset of Noto Emoji under the [SIL Open Font License 1.1](https://github.com/khmkit/kha_slug/blob/main/Test/Assets/OFL.txt).
