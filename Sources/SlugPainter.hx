package;

import kha.graphics4.Graphics;
import kha.graphics4.Graphics2;

/** Flushes `SlugFont`'s batch when `Graphics2` switches painters, changes scissor, or ends. **/
class SlugPainter {
	static final flushCb:Graphics->Void = SlugFont.flushBatch;

	public static function ensure(g2:Graphics2):Void {
		if (g2.flushCallback == flushCb) g2.flushCallback = null;
		g2.flush();
		g2.flushCallback = flushCb;
	}
}
