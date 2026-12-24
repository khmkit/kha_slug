package;

import SlugFont.SlugStyle;
import kha.Assets;
import kha.Color;
import kha.Framebuffer;
import kha.System;
import kha.input.Keyboard;
import kha.math.FastMatrix4;

class Main {
	public static function main() {
		System.start({
			title: "Slug",
			width: 1024,
			height: 768,
			html5: {
				responsive: true
			}
		}, function(_) {
			Assets.loadEverything(function() {
				Keyboard.disableSystemInterventions(None);
				slugFont = new SlugFont(Assets.fonts.Karla_Regular);
				emojiFont = new SlugFont(Assets.fonts.DemoEmoji);
				System.notifyOnFrames(render);
			});
		});
	}

	static var slugFont:SlugFont;
	static var emojiFont:SlugFont;

	static function render(frames:Array<Framebuffer>):Void {
		final fb = frames[0];
		final w = fb.width;
		final h = fb.height;

		// optional: override the default window projection
		SlugFont.batchProjection = FastMatrix4.orthogonalProjection(0, w, h, 0, 0.1, 1000);
		SlugFont.batchWidth = w;
		SlugFont.batchHeight = h;

		final g = fb.g4;
		g.begin();
		g.clear(0xFF005F6A);

		slugFont.drawText(g, "Slug is rendering!", 60, 20, {
			size: 96,
			shadowOffsetX: 4,
			shadowOffsetY: 6,
			shadowColor: 0xA0000000
		});
		// stroke width is a fraction of the em size
		slugFont.drawText(g, "Stroked outline text", 60, 150, {
			size: 48,
			color: Yellow,
			strokeWidthEm: 0.04
		});
		slugFont.drawText(g, "Stroke + shadow", 60, 220, {
			size: 48,
			color: Cyan,
			strokeWidthEm: 0.03,
			strokeColor: 0xDC141414,
			shadowOffsetX: 3,
			shadowOffsetY: 5,
			shadowColor: 0xB4000000
		});
		slugFont.drawText(g, "The quick brown fox jumps over the lazy dog.", 60, 300, {
			size: 16,
			color: Yellow
		});
		slugFont.drawText(g, "0123456789 .,!?", 60, 335, {size: 36, color: Cyan});
		final small:SlugStyle = {size: 24};
		slugFont.drawText(g, "Café · Zürich · Kraków · São Paulo", 60, 395, small);
		slugFont.drawText(g, "emoji:", 60, 435, small);

		slugFont.drawText(g, "Big Stroke", 60, 585, {
			size: 128,
			color: Yellow,
			strokeWidthEm: 0.15
		});

		emojiFont.drawText(g, "😭❤️✅💪💀🎉😄", 140, 428, {size: 32});
		SlugFont.flushBatch(g);
		g.end();

		drawWithPainter(fb);
	}

	static function drawWithPainter(fb:Framebuffer):Void {
		final g2 = fb.g2;
		g2.begin(false);
		g2.color = 0xFF003C46;
		g2.fillRect(50, 480, 560, 95);
		g2.fontSize = 32;
		g2.color = White;
		slugFont.drawText(g2, "Painter text 1 (batched)", 60, 488, {strokeWidthEm: 0.03});
		slugFont.drawText(g2, "Painter text 2 (auto-flushed)", 60, 532, {
			color: Cyan,
			strokeWidthEm: 0.03
		});
		g2.end();
	}
}
