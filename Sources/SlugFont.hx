package;

import haxe.ds.Vector;
import haxe.io.Bytes;
import kha.Blob;
import kha.Color;
import kha.Font;
import kha.Image;
import kha.Kravur;
import kha.Shaders;
import kha.System;
import kha.arrays.Float32Array;
import kha.graphics2.Graphics as Graphics2D;
import kha.graphics2.truetype.StbTruetype.StbTruetype;
import kha.graphics2.truetype.StbTruetype.Stbtt_fontinfo;
import kha.graphics2.truetype.StbTruetype.Stbtt_vertex;
import kha.graphics4.BlendingFactor;
import kha.graphics4.ConstantLocation;
import kha.graphics4.CullMode;
import kha.graphics4.Graphics;
import kha.graphics4.Graphics2;
import kha.graphics4.IndexBuffer;
import kha.graphics4.MipMapFilter;
import kha.graphics4.PipelineState;
import kha.graphics4.TextureAddressing;
import kha.graphics4.TextureFilter;
import kha.graphics4.TextureUnit;
import kha.graphics4.Usage;
import kha.graphics4.VertexBuffer;
import kha.graphics4.VertexStructure;
import kha.math.FastMatrix3;
import kha.math.FastMatrix4;

using haxe.iterators.StringIteratorUnicode;

@:structInit
class SlugGradient {
	public var startX:Float;
	public var startY:Float;
	public var endX:Float;
	public var endY:Float;
	public var colors:Array<Color>;
}

/** Drawing options for a line of text. **/
@:structInit
class SlugStyle {
	/** Em size in pixels. Inherits `g2.fontSize` with Graphics2, required with Graphics4. **/
	public final size:Null<Float>;
	/** Fill color. Defaults to `g2.color` with Graphics2 and white with Graphics4. **/
	public final color:Null<Color>;
	/** Outer stroke width as a fraction of the em size, e.g. 0.04 for 4%. **/
	public final strokeWidthEm:Float;
	public final strokeColor:Color;
	/** Shadow offsets in local pixels. Leave both at zero to disable the shadow. **/
	public final shadowOffsetX:Float;
	public final shadowOffsetY:Float;
	public final shadowColor:Color;
	/** Include the stroke in the shadow silhouette. **/
	public final shadowStroke:Bool;
	public final gradient:Null<SlugGradient>;
	/** 2D transform applied to the text. **/
	public final matrix:Null<FastMatrix3>;
	public final pipeline:Null<SlugPipeline>;

	public inline function new(?size:Float, ?color:Color,
		strokeWidthEm:Float = 0, strokeColor:Color = Black,
		shadowOffsetX:Float = 0, shadowOffsetY:Float = 0, shadowColor:Color = Black,
		shadowStroke:Bool = false, ?gradient:SlugGradient, ?matrix:FastMatrix3,
		?pipeline:SlugPipeline) {
		this.size = size;
		this.color = color;
		this.strokeWidthEm = strokeWidthEm;
		this.strokeColor = strokeColor;
		this.shadowOffsetX = shadowOffsetX;
		this.shadowOffsetY = shadowOffsetY;
		this.shadowColor = shadowColor;
		this.shadowStroke = shadowStroke;
		this.gradient = gradient;
		this.matrix = matrix;
		this.pipeline = pipeline;
	}
}

/** Compiled Slug shader and its bindings. Reuse a pipeline for each blend mode. **/
class SlugPipeline {
	public final state:PipelineState;
	public final matrix:ConstantLocation;
	public final viewport:ConstantLocation;
	public final gradient:ConstantLocation;
	public final gradientCount:ConstantLocation;
	public final curves:TextureUnit;
	public final bands:TextureUnit;

	@:allow(SlugFont)
	static final structure = createStructure();

	static function createStructure():VertexStructure {
		final layout = new VertexStructure();
		layout.add("pos", Float32_4X);
		layout.add("tex", Float32_4X);
		layout.add("jac", Float32_4X);
		layout.add("bnd", Float32_4X);
		layout.add("col", UInt8_4X_Normalized);
		layout.add("grad", Float32_1X);
		return layout;
	}

	public function new(?configure:PipelineState->Void) {
		state = new PipelineState();
		state.inputLayout = [structure];
		state.vertexShader = Shaders.slug_vert;
		state.fragmentShader = Shaders.slug_frag;
		state.cullMode = CullMode.None;
		state.blendSource = BlendingFactor.BlendOne;
		state.blendDestination = BlendingFactor.InverseSourceAlpha;
		state.alphaBlendSource = BlendingFactor.BlendOne;
		state.alphaBlendDestination = BlendingFactor.InverseSourceAlpha;
		if (configure != null) configure(state);
		state.compile();
		matrix = state.getConstantLocation("slug_matrix");
		viewport = state.getConstantLocation("slug_viewport");
		gradient = state.getConstantLocation("slug_gradient");
		gradientCount = state.getConstantLocation("slug_gradient_count");
		curves = state.getTextureUnit("curveTexture");
		bands = state.getTextureUnit("bandTexture");
	}
}

private class QCurve {
	public var p1x:Float;
	public var p1y:Float;
	public var p2x:Float;
	public var p2y:Float;
	public var p3x:Float;
	public var p3y:Float;

	public function new(p1x, p1y, p2x, p2y, p3x, p3y) {
		this.p1x = p1x;
		this.p1y = p1y;
		this.p2x = p2x;
		this.p2y = p2y;
		this.p3x = p3x;
		this.p3y = p3y;
	}

	public inline function maxX():Float
		return Math.max(Math.max(p1x, p2x), p3x);

	public inline function minX():Float
		return Math.min(Math.min(p1x, p2x), p3x);

	public inline function maxY():Float
		return Math.max(Math.max(p1y, p2y), p3y);

	public inline function minY():Float
		return Math.min(Math.min(p1y, p2y), p3y);

	public inline function isHorizontalLine():Bool
		return (p1y == p2y) && (p2y == p3y);

	public inline function isVerticalLine():Bool
		return (p1x == p2x) && (p2x == p3x);
}

private class SlugGlyph {
	public var glyphIndex:Int = 0;
	public var xMin:Float = 0;
	public var xMax:Float = 0;
	public var yMin:Float = 0;
	public var yMax:Float = 0;
	public var advanceWidth:Float = 0;
	public var texX:Int = 0;
	public var texY:Int = 0;
	public var packed:Bool = false;
	public var hasOutline:Bool = false;

	// baked in addGlyph
	public var emLeft:Float = 0;
	public var emRight:Float = 0;
	public var emTop:Float = 0;
	public var emBottom:Float = 0;
	public var packedZ:Int = 0;
	public var packedBandMax:Int = 0;
	public var bsx:Float = 0;
	public var bsy:Float = 0;
	public var box:Float = 0;
	public var boy:Float = 0;

	public function new() {}
}

private class FastGlyphMap {
	public var keys:Vector<Int>;
	public var values:Vector<SlugGlyph>;
	public var mask:Int;
	public var capacity:Int;
	public var count:Int;

	public function new(initialCap = 256) {
		capacity = 1;
		while (capacity < initialCap)
			capacity <<= 1;
		mask = capacity - 1;
		keys = new Vector<Int>(capacity);
		values = new Vector<SlugGlyph>(capacity);
		for (i in 0...capacity) keys[i] = 0;
		count = 0;
	}

	public inline function get(key:Int):SlugGlyph {
		var h = key * 0x9E3779B9;
		h ^= (h >>> 16);
		var idx = h & mask;
		var result:SlugGlyph = null;
		while (true) {
			final k = keys[idx];
			if (k == key) {
				result = values[idx];
				break;
			}
			if (k == 0) break;
			idx = (idx + 1) & mask;
		}
		return result;
	}

	public function set(key:Int, value:SlugGlyph):Void {
		if (count * 2 >= capacity) grow();
		var h = key * 0x9E3779B9;
		h ^= (h >>> 16);
		var idx = h & mask;
		while (true) {
			final k = keys[idx];
			if (k == key) {
				values[idx] = value;
				return;
			}
			if (k == 0) {
				keys[idx] = key;
				values[idx] = value;
				count++;
				return;
			}
			idx = (idx + 1) & mask;
		}
	}

	public function clear():Void {
		for (i in 0...capacity) {
			keys[i] = 0;
			values[i] = null;
		}
		count = 0;
	}

	function grow():Void {
		final oldCap = capacity;
		final oldKeys = keys;
		final oldValues = values;

		capacity <<= 1;
		mask = capacity - 1;
		keys = new Vector<Int>(capacity);
		values = new Vector<SlugGlyph>(capacity);
		for (i in 0...capacity) keys[i] = 0;

		for (i in 0...oldCap) {
			final k = oldKeys[i];
			if (k != 0) {
				var h = k * 0x9E3779B9;
				h ^= (h >>> 16);
				var idx = h & mask;
				while (keys[idx] != 0)
					idx = (idx + 1) & mask;
				keys[idx] = k;
				values[idx] = oldValues[i];
			}
		}
	}
}

/** GPU vector font renderer using the Slug algorithm. **/
class SlugFont {
	static inline var BAND_TEX_WIDTH = 4096;
	static inline var CURVE_TEX_WIDTH = 4096;
	static inline var INITIAL_TEX_HEIGHT = 8;
	static inline var MAX_TEX_HEIGHT = 1024;
	// band overlap (fraction of unitsPerEm) to avoid seams at band boundaries
	static inline var BAND_EPS_EM_RATIO = 0.001;
	static inline var INITIAL_QUAD_CAP = 512;
	// bit in vGlyph.w marking gradient-filled quads
	static inline var GRADIENT_FLAG = 0x2000;
	static inline var KERN_CACHE_MASK = 511;

	static var defaultPipeline:SlugPipeline;
	static var _mvp:FastMatrix4 = FastMatrix4.identity();
	static final _gradData = new Float32Array(32);

	var fontInfo:Stbtt_fontinfo;
	var hasKern:Bool = false;
	var numOfLongHorMetrics:Int = 0;

	public var unitsPerEm(default, null):Float;
	public var ascent(default, null):Float;
	public var descent(default, null):Float;
	public var lineGap(default, null):Float;

	var glyphCache = new FastGlyphMap();
	var kernKeys:Vector<Int> = null;
	var kernVals:Vector<Int> = null;
	var curveImage:Image = null;
	var bandImage:Image = null;
	var curveBytes:Bytes;
	var bandBytes:Bytes;
	var curveTexHeight:Int = INITIAL_TEX_HEIGHT;
	var bandTexHeight:Int = INITIAL_TEX_HEIGHT;
	var curveCursorX:Int = 0;
	var curveCursorY:Int = 0;
	var bandCursorX:Int = 0;
	var bandCursorY:Int = 0;
	var uploadedCurves = 0;
	var uploadedBands = 0;
	var texturesDirty:Bool = false;
	var cacheEvicted:Bool = false;

	// scratch buffers reused across passes
	var runFillGlyphs:Array<SlugGlyph> = [];
	var runStrokeGlyphs:Array<SlugGlyph> = [];
	var runPenX:Array<Float> = [];

	// high 11 bits: stroke (em * 1000), low 21 bits: codepoint
	// non-zero (0 = empty slot)
	static inline function glyphKey(cp:Int, strokeWidthEm:Float):Int {
		final q = if (strokeWidthEm <= 0) 0 else {
			final r = Std.int(strokeWidthEm * 1000 + 0.5);
			r < 1 ? 1 : (r > 2047 ? 2047 : r);
		};
		final k = (q << 21) | (cp & 0x1FFFFF);
		return k != 0 ? k : 0x1FFFFF;
	}

	static inline function chooseBandCount(curveCount:Int):Int {
		return if (curveCount <= 6) 4 else if (curveCount <= 24) 8 else if (curveCount <= 64)
			16 else if (curveCount <= 160) 24 else 32;
	}

	inline function ensureGlyph(cp:Int, strokeWidthEm:Float):SlugGlyph {
		final key = glyphKey(cp, strokeWidthEm);
		final g = glyphCache.get(key);
		return (g != null && g.packed) ? g : addGlyph(cp, strokeWidthEm, key, g);
	}

	inline function getGlyphAdvance(gi:Int):Int {
		final idx = gi < numOfLongHorMetrics ? gi : (numOfLongHorMetrics - 1);
		return fontInfo.data.readS16BE(fontInfo.hmtx + 4 * idx);
	}

	inline function getKernAdvance(prevGi:Int, gi:Int):Int {
		final key = (prevGi << 16) | (gi & 0xFFFF);
		// 0 is reserved for empty slots
		if (key == 0) return StbTruetype.stbtt_GetGlyphKernAdvance(fontInfo, prevGi, gi);
		var h = key * 0x9E3779B9;
		h ^= (h >>> 16);
		final idx = h & KERN_CACHE_MASK;
		if (kernKeys[idx] == key) return kernVals[idx];
		final adv = StbTruetype.stbtt_GetGlyphKernAdvance(fontInfo, prevGi, gi);
		kernKeys[idx] = key;
		kernVals[idx] = adv;
		return adv;
	}

	static var batch = new SlugBatch();

	/** Projection and viewport overrides for direct Graphics4 rendering. **/
	public static var batchProjection:FastMatrix4 = null;
	public static var batchWidth:Int = 0;
	public static var batchHeight:Int = 0;

	public function new(font:Font) {
		final kravur:Kravur = cast font;
		final blob:Blob = @:privateAccess kravur.blob;
		final index = @:privateAccess kravur.fontIndex;
		var offset = StbTruetype.stbtt_GetFontOffsetForIndex(blob, index < 0 ? 0 : index);
		if (offset == -1 && index != 0)
			offset = StbTruetype.stbtt_GetFontOffsetForIndex(blob, 0);
		fontInfo = new Stbtt_fontinfo();
		if (offset < 0 || !StbTruetype.stbtt_InitFont(fontInfo, blob, offset))
			throw "Unable to initialize Slug font";
		hasKern = fontInfo.kern != 0;
		if (hasKern) {
			kernKeys = new Vector<Int>(KERN_CACHE_MASK + 1);
			kernVals = new Vector<Int>(KERN_CACHE_MASK + 1);
			for (i in 0...(KERN_CACHE_MASK + 1)) kernKeys[i] = 0;
		}
		numOfLongHorMetrics = blob.readU16BE(fontInfo.hhea + 34);
		unitsPerEm = blob.readU16BE(fontInfo.head + 18);
		final vm = StbTruetype.stbtt_GetFontVMetrics(fontInfo);
		ascent = vm.ascent;
		descent = vm.descent;
		lineGap = vm.lineGap;
	}

	/** Pre-pack glyphs for the given codepoints (optional, `drawText` packs on demand). **/
	public function prepareGlyphs(codepoints:String, strokeWidthEm:Float = 0):Void {
		for (cp in codepoints.unicodeIterator()) {
			ensureGlyph(cp, strokeWidthEm);
		}
	}

	public function measureText(text:String, pixelHeight:Float):Float {
		final scale = pixelHeight / unitsPerEm;
		var w = 0.0;
		var prevGi = -1;
		for (cp in text.unicodeIterator()) {
			final key = glyphKey(cp, 0);
			var g = glyphCache.get(key);
			if (g == null) {
				final gi = StbTruetype.stbtt_FindGlyphIndex(fontInfo, cp);
				g = new SlugGlyph();
				g.glyphIndex = gi;
				g.advanceWidth = getGlyphAdvance(gi);
				glyphCache.set(key, g);
			}
			final gi = g.glyphIndex;
			if (hasKern && prevGi >= 0 && gi >= 0) {
				w += getKernAdvance(prevGi, gi) * scale;
			}
			w += g.advanceWidth * scale;
			prevGi = gi;
		}
		return w;
	}

	public inline function lineHeight(pixelHeight:Float):Float {
		return (ascent - descent + lineGap) * pixelHeight / unitsPerEm;
	}

	/** Draw with the current Graphics2 font size and color. **/
	public extern inline overload function drawText(g:Graphics2D, text:String,
		x:Float, y:Float):Void {
		drawText(g, text, x, y, {});
	}

	/**
		Draw a line with its top left at (x, y). The baseline is at
		`y + ascent * size / unitsPerEm`. Graphics2 flushes the batch
		automatically on painter changes and `end()`.
	**/
	public extern inline overload function drawText(g:Graphics2D, text:String,
		x:Float, y:Float, style:SlugStyle):Void {
		final g2 = @:privateAccess Graphics2.current;
		if (g2 == null || g2 != g) throw "Slug text requires an active Graphics2 pass";
		final g4 = @:privateAccess g2.g;
		drawText(g4, text, x, y, style.size ?? g2.fontSize, style.color ?? g2.color, style);
	}

	/** Draw a line at (x, y). With Graphics4 alone, call `SlugFont.flushBatch(g)` after drawing text. **/
	public extern inline overload function drawText(g:Graphics, text:String,
		x:Float, y:Float, style:SlugStyle):Void {
		if (style.size == null) throw "Slug text requires an explicit size with Graphics4";
		drawText(g, text, x, y, style.size, style.color ?? White, style);
	}

	/** Explicit size and fill color override the corresponding style fields. **/
	public extern inline overload function drawText(g:Graphics, text:String,
		x:Float, y:Float, size:Float, color:Color, style:SlugStyle):Void {
		_drawText(g, text, x, y, size, color,
			style.strokeWidthEm, style.strokeColor,
			style.shadowOffsetX, style.shadowOffsetY, style.shadowColor,
			style.gradient, style.matrix, style.shadowStroke, style.pipeline);
	}

	function _drawText(g:Graphics, text:String,
		x:Float, y:Float, pixelHeight:Float, color:Color,
		strokeWidthEm:Float, strokeColor:Color,
		shadowOffsetX:Float, shadowOffsetY:Float, shadowColor:Color,
		gradient:Null<SlugGradient>, matrix:Null<FastMatrix3>, shadowStroke:Bool,
		pipeline:Null<SlugPipeline>):Void {
		if (text.length == 0 || pixelHeight <= 0) return;
		if (matrix != null
			&& Math.abs(matrix._00 * matrix._11 - matrix._10 * matrix._01) < 1e-8) return;

		final hasShadow = (shadowOffsetX != 0 || shadowOffsetY != 0) && shadowColor.Ab > 0;
		final hasStroke = strokeWidthEm > 0 && strokeColor.Ab > 0;
		final useStrokeShadow = shadowStroke && hasStroke;

		final scale = pixelHeight / unitsPerEm;
		var glyphCount = shapeRun(text, x, scale, hasStroke, strokeWidthEm);
		// eviction invalidates glyphs packed earlier in the same run
		if (cacheEvicted) glyphCount = shapeRun(text, x, scale, hasStroke, strokeWidthEm);
		if (glyphCount == 0) return;

		if (pipeline == null) {
			if (defaultPipeline == null) defaultPipeline = new SlugPipeline();
			pipeline = defaultPipeline;
		}
		final passes = 1 + (hasShadow ? 1 : 0) + (hasStroke ? 1 : 0);
		beginBatch(g, glyphCount * passes, pipeline, gradient);

		if (hasShadow) {
			_drawPass(useStrokeShadow ? runStrokeGlyphs : runFillGlyphs, glyphCount,
				shadowOffsetX, y + shadowOffsetY, pixelHeight, shadowColor, null, matrix);
		}
		if (hasStroke) {
			_drawPass(runStrokeGlyphs, glyphCount, 0.0, y, pixelHeight, strokeColor, null, matrix);
		}
		_drawPass(runFillGlyphs, glyphCount, 0.0, y, pixelHeight, color, gradient, matrix);
	}

	function shapeRun(text:String, penX:Float, scale:Float, hasStroke:Bool, strokeWidthEm:Float):Int {
		cacheEvicted = false;
		var count = 0;
		var hasOutline = false;
		var prevGi = -1;
		for (cp in text.unicodeIterator()) {
			final fillGlyph = ensureGlyph(cp, 0);
			hasOutline = hasOutline || fillGlyph.hasOutline;
			final strokeGlyph = hasStroke ? ensureGlyph(cp, strokeWidthEm) : null;
			final gi = fillGlyph.glyphIndex;
			if (hasKern && prevGi >= 0 && gi >= 0) {
				penX += getKernAdvance(prevGi, gi) * scale;
			}
			prevGi = gi;
			runFillGlyphs[count] = fillGlyph;
			if (hasStroke) runStrokeGlyphs[count] = strokeGlyph;
			runPenX[count] = penX;
			penX += fillGlyph.advanceWidth * scale;
			count++;
		}
		return hasOutline ? count : 0;
	}

	static function activeGraphics2(g:Graphics):Null<Graphics2> {
		final g2 = @:privateAccess Graphics2.current;
		return g2 != null && @:privateAccess g2.g == g ? g2 : null;
	}

	function beginBatch(g:Graphics, needed:Int, pipeline:SlugPipeline, ?gradient:SlugGradient):Void {
		final b = batch;
		// different gradient stop colors cannot share a draw (uniform)
		final gradientMismatch = gradient != null && b.gradCount > 0
			&& !gradientColorsMatch(b, gradient);
		if (b.quadCount == 0 || b.g != g) {
			if (b.quadCount > 0) flushBatch(b.g);
			// a painter switch drains the batch
			// internal batch splits keep the same painter
			final g2 = activeGraphics2(g);
			if (g2 != null) SlugPainter.ensure(g2);
		} else if (b.font != this
			|| b.pipeline != pipeline
			|| gradientMismatch
			|| b.bufferStart + b.quadCount + needed > b.cap) {
			flushBatch(b.g);
		}
		if (b.quadCount == 0) {
			if (needed > b.cap) ensureGeometryCapacity(needed);
			if (b.bufferStart + needed > b.cap) b.bufferStart = 0;
			final lockVerts = (b.cap - b.bufferStart) * 4;
			b.vertices = b.vb.lock(b.bufferStart * 4, lockVerts);
			b.g = g;
			b.font = this;
			b.pipeline = pipeline;
		}
		// first gradient fill sets the batch uniform, earlier solid quads ignore it
		if (gradient != null && b.gradCount == 0) snapshotGradient(b, gradient);
	}

	function _drawPass(glyphs:Array<SlugGlyph>, count:Int, offsetX:Float, y:Float, pixelHeight:Float,
		color:Color, ?gradient:SlugGradient, ?matrix:FastMatrix3):Void {
		final b = batch;
		final scale = pixelHeight / unitsPerEm;
		final baselineY = y + ascent * scale;
		final useGradient = gradient != null && gradient.colors.length > 0;
		final gradFlagBits = useGradient ? (GRADIENT_FLAG << 16) : 0;
		final colorVal = (color.Ab << 24) | (color.Bb << 16) | (color.Gb << 8) | color.Rb;

		var m00 = 1.0, m10 = 0.0, m20 = 0.0;
		var m01 = 0.0, m11 = 1.0, m21 = 0.0;
		var jacX = 1.0 / pixelHeight, jacY = 0.0, jacZ = 0.0, jacW = -1.0 / pixelHeight;
		var d1x = 1.0, d1y = 1.0, d2x = 1.0, d2y = -1.0;

		if (matrix != null) {
			m00 = matrix._00;
			m10 = matrix._10;
			m20 = matrix._20;
			m01 = matrix._01;
			m11 = matrix._11;
			m21 = matrix._21;

			// 2x2 inverse Jacobian mapping transformed displacement `d` back to em-space:
			// A = pixelHeight * [[m00, -m10], [m01, -m11]]  =>  A^-1 = (1 / (pixelHeight * det)) * [[m11, -m10], [m01, -m00]]
			final invDet = 1.0 / (pixelHeight * (m00 * m11 - m10 * m01));
			jacX = m11 * invDet;
			jacY = -m10 * invDet;
			jacZ = m01 * invDet;
			jacW = -m00 * invDet;

			final lxLen = Math.sqrt(m00 * m00 + m01 * m01);
			final lyLen = Math.sqrt(m10 * m10 + m11 * m11);
			final exX = lxLen > 1e-8 ? m00 / lxLen : 1.0;
			final exY = lxLen > 1e-8 ? m01 / lxLen : 0.0;
			final eyX = lyLen > 1e-8 ? m10 / lyLen : 0.0;
			final eyY = lyLen > 1e-8 ? m11 / lyLen : 1.0;

			d1x = exX + eyX;
			d1y = exY + eyY;
			d2x = exX - eyX;
			d2y = exY - eyY;
		}

		var gradDx = 0.0, gradDy = 0.0, gradStartX = 0.0, gradStartY = 0.0;
		if (useGradient) {
			final dx = gradient.endX - gradient.startX;
			final dy = gradient.endY - gradient.startY;
			final len2 = dx * dx + dy * dy;
			if (len2 > 0) {
				final invLen2 = 1.0 / len2;
				gradDx = dx * invLen2;
				gradDy = dy * invLen2;
			}
			gradStartX = gradient.startX;
			gradStartY = gradient.startY;
		}

		inline function getGradT(lx:Float, ly:Float):Float {
			if (!useGradient) return -1.0;
			return (lx - gradStartX) * gradDx + (ly - gradStartY) * gradDy;
		}

		final vbData = b.vertices;
		var vi = b.quadCount * 4;
		var written = 0;
		for (i in 0...count) {
			final glyph = glyphs[i];
			if (glyph == null || !glyph.hasOutline) continue;

			final penX = runPenX[i] + offsetX;
			final lxLeft = penX + glyph.xMin * scale;
			final lxRight = penX + glyph.xMax * scale;
			final lyTop = baselineY - glyph.yMax * scale;
			final lyBottom = baselineY - glyph.yMin * scale;
			final tTL = getGradT(lxLeft, lyTop);
			final tTR = getGradT(lxRight, lyTop);
			final tBR = getGradT(lxRight, lyBottom);
			final tBL = getGradT(lxLeft, lyBottom);

			final tlX = m00 * lxLeft + m10 * lyTop + m20;
			final tlY = m01 * lxLeft + m11 * lyTop + m21;
			final trX = m00 * lxRight + m10 * lyTop + m20;
			final trY = m01 * lxRight + m11 * lyTop + m21;
			final brX = m00 * lxRight + m10 * lyBottom + m20;
			final brY = m01 * lxRight + m11 * lyBottom + m21;
			final blX = m00 * lxLeft + m10 * lyBottom + m20;
			final blY = m01 * lxLeft + m11 * lyBottom + m21;

			final packedW = glyph.packedBandMax | gradFlagBits;
			writeCorner(vbData, vi +
				0, tlX, tlY, -d1x, -d1y, glyph.emLeft, glyph.emTop, glyph.packedZ, packedW, jacX, jacY, jacZ, jacW, glyph.bsx, glyph.bsy, glyph.box, glyph.boy, colorVal, tTL);
			writeCorner(vbData, vi +
				1, trX, trY, d2x, d2y, glyph.emRight, glyph.emTop, glyph.packedZ, packedW, jacX, jacY, jacZ, jacW, glyph.bsx, glyph.bsy, glyph.box, glyph.boy, colorVal, tTR);
			writeCorner(vbData, vi +
				2, brX, brY, d1x, d1y, glyph.emRight, glyph.emBottom, glyph.packedZ, packedW, jacX, jacY, jacZ, jacW, glyph.bsx, glyph.bsy, glyph.box, glyph.boy, colorVal, tBR);
			writeCorner(vbData, vi +
				3, blX, blY, -d2x, -d2y, glyph.emLeft, glyph.emBottom, glyph.packedZ, packedW, jacX, jacY, jacZ, jacW, glyph.bsx, glyph.bsy, glyph.box, glyph.boy, colorVal, tBL);
			vi += 4;
			written++;
		}

		b.quadCount += written;
	}

	// copy stops so caller mutations don't affect the pending batch
	static function snapshotGradient(b:SlugBatch, gradient:SlugGradient):Void {
		final n = Std.int(Math.min(gradient.colors.length, 8));
		b.gradCount = n;
		for (i in 0...n) b.gradColors[i] = gradient.colors[i];
	}

	static function gradientColorsMatch(b:SlugBatch, gradient:SlugGradient):Bool {
		final n = Std.int(Math.min(gradient.colors.length, 8));
		if (b.gradCount != n) return false;
		for (i in 0...n)
			if (b.gradColors[i] != (gradient.colors[i] : Int)) return false;
		return true;
	}

	/**
		Submit queued glyphs. Safe to call when the batch is empty.
		With Graphics4, set `batchProjection`, `batchWidth` and `batchHeight` before
		drawing to a custom viewport. The default projection uses the window size.
	**/
	public static function flushBatch(g:Graphics):Void {
		final b = batch;
		if (b.quadCount == 0 || g == null || b.vb == null) return;

		final drawQuads = b.quadCount;
		b.vb.unlock(drawQuads * 4);

		final pipeline = b.pipeline;
		g.setPipeline(pipeline.state);

		final g2 = activeGraphics2(g);
		var projection = batchProjection;
		var w = batchWidth;
		var h = batchHeight;
		if (g2 != null) {
			projection = @:privateAccess g2.projectionMatrix;
			w = projection._00 != 0 ? Math.round(2 / Math.abs(projection._00)) : 0;
			h = projection._11 != 0 ? Math.round(2 / Math.abs(projection._11)) : 0;
		}
		if (w <= 0 || h <= 0) {
			w = System.windowWidth();
			h = System.windowHeight();
		}
		if (projection != null) {
			_mvp.setFrom(projection);
		} else {
			_mvp.setFrom(FastMatrix4.orthogonalProjection(0, w, h, 0, 0.1, 1000));
		}
		g.setMatrix(pipeline.matrix, _mvp);
		g.setFloat4(pipeline.viewport, w, h, 0, 0);

		final gradCount = b.gradCount;
		g.setInt(pipeline.gradientCount, gradCount);
		if (gradCount > 0) {
			for (i in 0...gradCount) {
				final c:Color = b.gradColors[i];
				_gradData[i * 4 + 0] = c.R;
				_gradData[i * 4 + 1] = c.G;
				_gradData[i * 4 + 2] = c.B;
				_gradData[i * 4 + 3] = c.A;
			}
			g.setFloats(pipeline.gradient, _gradData);
		}

		final font = b.font;
		if (font.texturesDirty || font.curveImage == null || font.bandImage == null) {
			font.uploadAndBindTextures(g, pipeline);
		} else {
			g.setTexture(pipeline.curves, font.curveImage);
			g.setTexture(pipeline.bands, font.bandImage);
		}
		g.setTextureParameters(pipeline.curves, TextureAddressing.Clamp, TextureAddressing.Clamp, TextureFilter.PointFilter, TextureFilter.PointFilter, MipMapFilter.NoMipFilter);
		g.setTextureParameters(pipeline.bands, TextureAddressing.Clamp, TextureAddressing.Clamp, TextureFilter.PointFilter, TextureFilter.PointFilter, MipMapFilter.NoMipFilter);

		g.setVertexBuffer(b.vb);
		g.setIndexBuffer(b.ib);
		g.drawIndexedVertices(b.bufferStart * 6, drawQuads * 6);

		b.bufferStart += drawQuads;
		if (b.bufferStart >= b.cap) b.bufferStart = 0;
		b.reset();
	}

	/** Destroy GPU textures and free memory for this font. **/
	public function destroy():Void {
		if (batch.font == this) {
			if (batch.vertices != null && batch.vb != null) batch.vb.unlock(0);
			batch.reset();
		}
		if (curveImage != null) {
			curveImage.unload();
			curveImage = null;
		}
		if (bandImage != null) {
			bandImage.unload();
			bandImage = null;
		}
		curveBytes = null;
		bandBytes = null;
		fontInfo = null;
		glyphCache.clear();
		kernKeys = null;
		kernVals = null;
		runFillGlyphs.resize(0);
		runStrokeGlyphs.resize(0);
		runPenX.resize(0);
	}

	/** Free global batch vertex and index buffers. **/
	public static function destroyBatch():Void {
		if (batch.vertices != null && batch.vb != null) batch.vb.unlock(0);
		if (batch.vb != null) {
			batch.vb.delete();
			batch.vb = null;
		}
		if (batch.ib != null) {
			batch.ib.delete();
			batch.ib = null;
		}
		batch.cap = 0;
		batch.bufferStart = 0;
		batch.reset();
	}

	static inline function writeCorner(vbData:Float32Array, vertIdx:Int,
		sx:Float, sy:Float, nx:Float, ny:Float,
		ex:Float, ey:Float,
		packedZ:Int, packedW:Int,
		jacX:Float, jacY:Float, jacZ:Float, jacW:Float,
		bsx:Float, bsy:Float, box:Float, boy:Float,
		colorAbgr:Int, gradT:Float):Void {
		final base = vertIdx * 18 * 4;
		vbData.setFloat32(base + 0, sx);
		vbData.setFloat32(base + 4, sy);
		vbData.setFloat32(base + 8, nx);
		vbData.setFloat32(base + 12, ny);
		vbData.setFloat32(base + 16, ex);
		vbData.setFloat32(base + 20, ey);
		// tex.zw are uint bit-patterns unpacked via floatBitsToUint in the vertex shader
		vbData.setInt32(base + 24, packedZ);
		vbData.setInt32(base + 28, packedW);
		vbData.setFloat32(base + 32, jacX);
		vbData.setFloat32(base + 36, jacY);
		vbData.setFloat32(base + 40, jacZ);
		vbData.setFloat32(base + 44, jacW);
		vbData.setFloat32(base + 48, bsx);
		vbData.setFloat32(base + 52, bsy);
		vbData.setFloat32(base + 56, box);
		vbData.setFloat32(base + 60, boy);
		vbData.setUint32(base + 64, colorAbgr);
		vbData.setFloat32(base + 68, gradT);
	}

	static function ensureGeometryCapacity(quads:Int):Void {
		final b = batch;
		if (b.vb != null && b.cap >= quads) return;
		if (b.vb != null) {
			b.vb.delete();
			b.ib.delete();
		}
		b.cap = Std.int(Math.max(quads, b.cap > 0 ? b.cap * 2 : INITIAL_QUAD_CAP));
		b.bufferStart = 0;
		b.vb = new VertexBuffer(b.cap * 4, SlugPipeline.structure, Usage.DynamicUsage);
		b.ib = new IndexBuffer(b.cap * 6, Usage.StaticUsage);
		final ibData = b.ib.lock();
		for (k in 0...b.cap) {
			ibData[k * 6 + 0] = k * 4 + 0;
			ibData[k * 6 + 1] = k * 4 + 1;
			ibData[k * 6 + 2] = k * 4 + 2;
			ibData[k * 6 + 3] = k * 4 + 0;
			ibData[k * 6 + 4] = k * 4 + 2;
			ibData[k * 6 + 5] = k * 4 + 3;
		}
		b.ib.unlock();
	}

	function growCurveBytes(minRows:Int):Void {
		var newHeight = curveTexHeight;
		while (newHeight < minRows && newHeight < MAX_TEX_HEIGHT)
			newHeight <<= 1;
		if (newHeight < minRows) newHeight = minRows;
		final newBytes = Bytes.alloc(CURVE_TEX_WIDTH * newHeight * 16);
		final usedBytes = (curveCursorY * CURVE_TEX_WIDTH + curveCursorX) * 16;
		if (usedBytes > 0) newBytes.blit(0, curveBytes, 0, usedBytes);
		curveBytes = newBytes;
		curveTexHeight = newHeight;
	}

	function growBandBytes(minRows:Int):Void {
		var newHeight = bandTexHeight;
		while (newHeight < minRows && newHeight < MAX_TEX_HEIGHT)
			newHeight <<= 1;
		if (newHeight < minRows) newHeight = minRows;
		final newBytes = Bytes.alloc(BAND_TEX_WIDTH * newHeight * 8);
		final usedBytes = (bandCursorY * BAND_TEX_WIDTH + bandCursorX) * 8;
		if (usedBytes > 0) newBytes.blit(0, bandBytes, 0, usedBytes);
		bandBytes = newBytes;
		bandTexHeight = newHeight;
	}

	function evictGlyphCache():Void {
		if (batch.font == this && batch.quadCount > 0 && batch.g != null) {
			flushBatch(batch.g);
		}
		glyphCache.clear();
		uploadedCurves = 0;
		uploadedBands = 0;
		curveCursorX = 0;
		curveCursorY = 0;
		bandCursorX = 0;
		bandCursorY = 0;
		texturesDirty = true;
		cacheEvicted = true;
	}

	function addGlyph(cp:Int, strokeWidthEm:Float, key:Int, ?existing:SlugGlyph):SlugGlyph {
		final glyph = existing != null ? existing : {
			final g = new SlugGlyph();
			final base = strokeWidthEm > 0 ? glyphCache.get(glyphKey(cp, 0)) : null;
			if (base != null) {
				g.glyphIndex = base.glyphIndex;
				g.advanceWidth = base.advanceWidth;
			} else {
				final gi = StbTruetype.stbtt_FindGlyphIndex(fontInfo, cp);
				g.glyphIndex = gi;
				g.advanceWidth = getGlyphAdvance(gi);
			}
			g;
		};
		glyph.packed = true;

		var curves = extractCurves(glyph.glyphIndex);
		if (strokeWidthEm > 0) {
			curves = expandCurves(curves, strokeWidthEm * unitsPerEm);
		}

		if (curves.length == 0) {
			glyph.hasOutline = false;
			glyphCache.set(key, glyph);
			return glyph;
		}

		var minX = 1e30, maxX = -1e30, minY = 1e30, maxY = -1e30;
		for (c in curves) {
			if (c.minX() < minX) minX = c.minX();
			if (c.maxX() > maxX) maxX = c.maxX();
			if (c.minY() < minY) minY = c.minY();
			if (c.maxY() > maxY) maxY = c.maxY();
		}
		glyph.xMin = minX;
		glyph.xMax = maxX;
		glyph.yMin = minY;
		glyph.yMax = maxY;
		glyph.hasOutline = true;

		final nBands = chooseBandCount(curves.length);
		packGlyph(curves, glyph, nBands);

		final invEm = 1.0 / unitsPerEm;
		final bandMax = nBands - 1;
		glyph.emLeft = glyph.xMin * invEm;
		glyph.emRight = glyph.xMax * invEm;
		glyph.emTop = glyph.yMax * invEm;
		glyph.emBottom = glyph.yMin * invEm;
		glyph.packedZ = (glyph.texY << 16) | (glyph.texX & 0xFFFF);
		glyph.packedBandMax = (bandMax << 16) | bandMax;
		glyph.bsx = nBands / Math.max((glyph.xMax - glyph.xMin) * invEm, 1e-6);
		glyph.bsy = nBands / Math.max((glyph.yMax - glyph.yMin) * invEm, 1e-6);
		glyph.box = -glyph.xMin * invEm * glyph.bsx;
		glyph.boy = -glyph.yMin * invEm * glyph.bsy;

		glyphCache.set(key, glyph);
		texturesDirty = true;
		return glyph;
	}

	function extractCurves(glyphIndex:Int):Array<QCurve> {
		final verts:Vector<Stbtt_vertex> = StbTruetype.stbtt_GetGlyphShape(fontInfo, glyphIndex);
		final curves:Array<QCurve> = [];
		if (verts == null) return curves;
		var curX = 0.0, curY = 0.0;
		for (i in 0...verts.length) {
			final v = verts[i];
			if (v == null) break;
			final x:Float = v.x, y:Float = v.y;
			switch (v.type) {
				case StbTruetype.STBTT_vmove:
					curX = x;
					curY = y;
				case StbTruetype.STBTT_vline:
					if (x == curX && y == curY) continue;
					final mx = (curX + x) * 0.5, my = (curY + y) * 0.5;
					curves.push(new QCurve(curX, curY, mx, my, x, y));
					curX = x;
					curY = y;
				case StbTruetype.STBTT_vcurve:
					if (x == curX && y == curY && v.cx == curX && v.cy == curY) continue;
					curves.push(new QCurve(curX, curY, v.cx, v.cy, x, y));
					curX = x;
					curY = y;
				case StbTruetype.STBTT_vcubic:
					final c1x:Float = v.cx, c1y:Float = v.cy;
					final c2x:Float = v.cx1, c2y:Float = v.cy1;
					if (x == curX
						&& y == curY
						&& c1x == curX
						&& c1y == curY
						&& c2x == curX
						&& c2y == curY) continue;
					final l1x = (curX + c1x) * 0.5, l1y = (curY + c1y) * 0.5;
					final mx = (c1x + c2x) * 0.5, my = (c1y + c2y) * 0.5;
					final r2x = (c2x + x) * 0.5, r2y = (c2y + y) * 0.5;
					final l2x = (l1x + mx) * 0.5, l2y = (l1y + my) * 0.5;
					final r1x = (mx + r2x) * 0.5, r1y = (my + r2y) * 0.5;
					final midX = (l2x + r1x) * 0.5, midY = (l2y + r1y) * 0.5;
					final q1x = (3.0 * (l1x + l2x) - (curX + midX)) * 0.25;
					final q1y = (3.0 * (l1y + l2y) - (curY + midY)) * 0.25;
					final q2x = (3.0 * (r1x + r2x) - (midX + x)) * 0.25;
					final q2y = (3.0 * (r1y + r2y) - (midY + y)) * 0.25;
					if (midX != curX || midY != curY || q1x != curX || q1y != curY) {
						curves.push(new QCurve(curX, curY, q1x, q1y, midX, midY));
					}
					if (x != midX || y != midY || q2x != midX || q2y != midY) {
						curves.push(new QCurve(midX, midY, q2x, q2y, x, y));
					}
					curX = x;
					curY = y;
				default:
			}
		}
		return curves;
	}

	function expandCurves(curves:Array<QCurve>, d:Float):Array<QCurve> {
		if (curves.length == 0 || d == 0) return curves;
		final out:Array<QCurve> = [];

		var contours:Array<Array<QCurve>> = [];
		var currentContour:Array<QCurve> = [];
		for (c in curves) {
			if (currentContour.length > 0) {
				var last = currentContour[currentContour.length - 1];
				if (Math.abs(last.p3x - c.p1x) > 1e-3 || Math.abs(last.p3y - c.p1y) > 1e-3) {
					contours.push(currentContour);
					currentContour = [];
				}
			}
			currentContour.push(c);
		}
		if (currentContour.length > 0) contours.push(currentContour);

		// determine outer contour winding sign (CW < 0 in TTF, CCW > 0 in CFF/OTF) so outward
		// normals always expand out and collapsed inner hole contours can be dropped
		var maxBoxArea = -1.0;
		var outerSign = -1.0;
		final contourAreas:Array<Float> = [];
		final contourMinDim:Array<Float> = [];
		for (contour in contours) {
			var signedArea = 0.0;
			var minX = 1e30, maxX = -1e30, minY = 1e30, maxY = -1e30;
			for (c in contour) {
				signedArea += (c.p1x * c.p2y - c.p2x * c.p1y) + (c.p2x * c.p3y - c.p3x * c.p2y);
				if (c.minX() < minX) minX = c.minX();
				if (c.maxX() > maxX) maxX = c.maxX();
				if (c.minY() < minY) minY = c.minY();
				if (c.maxY() > maxY) maxY = c.maxY();
			}
			final w = maxX - minX, h = maxY - minY;
			contourAreas.push(signedArea);
			contourMinDim.push(Math.min(w, h));
			if (w * h > maxBoxArea && Math.abs(signedArea) > 1e-3) {
				maxBoxArea = w * h;
				outerSign = signedArea >= 0 ? 1.0 : -1.0;
			}
		}

		final normalSign = -outerSign;
		inline function getNormal(dx:Float, dy:Float):{x:Float, y:Float} {
			var len = Math.sqrt(dx * dx + dy * dy);
			if (len < 1e-5) return {x: 0.0, y: 0.0};
			return {x: -dy / len * normalSign, y: dx / len * normalSign};
		}

		for (ci => contour in contours) {
			if ((contourAreas[ci] * outerSign) < 0 && contourMinDim[ci] <= d * 2.05) continue;
			var offsetCurves:Array<{
				p1x:Float,
				p1y:Float,
				p2x:Float,
				p2y:Float,
				p3x:Float,
				p3y:Float,
				orig_p3x:Float,
				orig_p3y:Float,
				n1x:Float,
				n1y:Float,
				n2x:Float,
				n2y:Float
			}> = [];
			for (i in 0...contour.length) {
				var c = contour[i];
				var t1x = c.p2x - c.p1x, t1y = c.p2y - c.p1y;
				if (Math.abs(t1x) < 1e-3 && Math.abs(t1y) < 1e-3) {
					t1x = c.p3x - c.p1x;
					t1y = c.p3y - c.p1y;
				}
				var t2x = c.p3x - c.p2x, t2y = c.p3y - c.p2y;
				if (Math.abs(t2x) < 1e-3 && Math.abs(t2y) < 1e-3) {
					t2x = c.p3x - c.p1x;
					t2y = c.p3y - c.p1y;
				}
				if (Math.abs(t1x) < 1e-3 && Math.abs(t1y) < 1e-3) continue;

				var n1 = getNormal(t1x, t1y);
				var n2 = getNormal(t2x, t2y);

				var p1x = c.p1x + n1.x * d;
				var p1y = c.p1y + n1.y * d;
				var p3x = c.p3x + n2.x * d;
				var p3y = c.p3y + n2.y * d;

				var det = t1x * t2y - t1y * t2x;
				var p2x = c.p2x + (n1.x + n2.x) * 0.5 * d;
				var p2y = c.p2y + (n1.y + n2.y) * 0.5 * d;

				if (Math.abs(det) > 1e-3) {
					var dx = p3x - p1x;
					var dy = p3y - p1y;
					var u = (dx * t2y - dy * t2x) / det;
					var testP2x = p1x + u * t1x;
					var testP2y = p1y + u * t1y;
					var len2 = (testP2x - c.p2x) * (testP2x - c.p2x) +
						(testP2y - c.p2y) * (testP2y - c.p2y);
					if (len2 <= d * d * 16) {
						p2x = testP2x;
						p2y = testP2y;
					}
				}

				offsetCurves.push({
					p1x: p1x,
					p1y: p1y,
					p2x: p2x,
					p2y: p2y,
					p3x: p3x,
					p3y: p3y,
					orig_p3x: c.p3x,
					orig_p3y: c.p3y,
					n1x: n1.x,
					n1y: n1.y,
					n2x: n2.x,
					n2y: n2.y
				});
			}

			for (i in 0...offsetCurves.length) {
				var curr = offsetCurves[i];
				var prev = offsetCurves[(i - 1 + offsetCurves.length) % offsetCurves.length];
				if (Math.abs(prev.p3x - curr.p1x) > 1e-3 || Math.abs(prev.p3y - curr.p1y) > 1e-3) {
					var vx = prev.orig_p3x, vy = prev.orig_p3y;
					var nAx = prev.n2x, nAy = prev.n2y;
					var nBx = curr.n1x, nBy = curr.n1y;

					var cross = (nAx * nBy - nAy * nBx) * normalSign;
					var dot = nAx * nBx + nAy * nBy;

					if (cross < -1e-4 || (Math.abs(cross) <= 1e-4 && dot < -0.9)) {
						if (dot < 0.5) {
							var nx = nAx + nBx, ny = nAy + nBy;
							var nlen = Math.sqrt(nx * nx + ny * ny);
							if (nlen < 1e-5) {
								nx = nAy * normalSign;
								ny = -nAx * normalSign;
								nlen = 1.0;
							}
							nx /= nlen;
							ny /= nlen;

							var midX = vx + nx * d;
							var midY = vy + ny * d;

							var dot1 = nAx * nx + nAy * ny;
							var denom1 = 1.0 + dot1;
							if (denom1 < 1e-5) denom1 = 1e-5;
							var cp1x = vx + d * (nAx + nx) / denom1;
							var cp1y = vy + d * (nAy + ny) / denom1;
							out.push(new QCurve(prev.p3x, prev.p3y, cp1x, cp1y, midX, midY));

							var dot2 = nx * nBx + ny * nBy;
							var denom2 = 1.0 + dot2;
							if (denom2 < 1e-5) denom2 = 1e-5;
							var cp2x = vx + d * (nx + nBx) / denom2;
							var cp2y = vy + d * (ny + nBy) / denom2;
							out.push(new QCurve(midX, midY, cp2x, cp2y, curr.p1x, curr.p1y));
						} else {
							var denom = 1.0 + dot;
							if (denom < 1e-5) denom = 1e-5;
							var cpx = vx + d * (nAx + nBx) / denom;
							var cpy = vy + d * (nAy + nBy) / denom;
							out.push(new QCurve(prev.p3x, prev.p3y, cpx, cpy, curr.p1x, curr.p1y));
						}
					} else {
						var mx = (prev.p3x + curr.p1x) * 0.5;
						var my = (prev.p3y + curr.p1y) * 0.5;
						out.push(new QCurve(prev.p3x, prev.p3y, mx, my, curr.p1x, curr.p1y));
					}
				}
				out.push(new QCurve(curr.p1x, curr.p1y, curr.p2x, curr.p2y, curr.p3x, curr.p3y));
			}
		}
		return out;
	}

	static function placeBands(startX:Int, lists:Array<Array<Int>>, offsets:Vector<Int>):Int {
		var cur = lists.length;
		for (b in 0...lists.length) {
			final len = lists[b].length;
			final rowX = (startX + cur) & (BAND_TEX_WIDTH - 1);
			if (rowX + len > BAND_TEX_WIDTH) cur += BAND_TEX_WIDTH - rowX;
			offsets[b] = cur;
			cur += len;
		}
		return cur;
	}

	// bands are usually short, keep the general sort for complex outlines
	static function sortBand(list:Array<Int>, curves:Array<QCurve>, horizontal:Bool) {
		if (list.length > 32) {
			list.sort((a, b) -> {
				final ma = horizontal ? curves[a].maxX() : curves[a].maxY();
				final mb = horizontal ? curves[b].maxX() : curves[b].maxY();
				return mb > ma ? 1 : (mb < ma ? -1 : 0);
			});
			return;
		}
		for (i in 1...list.length) {
			final index = list[i];
			final c = curves[index];
			final max = horizontal ? c.maxX() : c.maxY();
			var j = i;
			while (j > 0) {
				final prev = curves[list[j - 1]];
				if ((horizontal ? prev.maxX() : prev.maxY()) >= max) break;
				list[j] = list[j - 1];
				j--;
			}
			list[j] = index;
		}
	}

	function packGlyph(curves:Array<QCurve>, glyph:SlugGlyph, nBands:Int):Void {
		final curveTexels = curves.length * 2;

		// bucket curves into nBands × nBands bands
		// lines parallel to a ray direction are skipped (they never produce a transverse crossing)
		final bandHeight = (glyph.yMax - glyph.yMin) / nBands;
		final bandWidth = (glyph.xMax - glyph.xMin) / nBands;
		final eps = unitsPerEm * BAND_EPS_EM_RATIO;
		final headerTexels = 2 * nBands;
		final lists:Array<Array<Int>> = [for (_ in 0...headerTexels) []];
		for (ci in 0...curves.length) {
			final c = curves[ci];
			if (!c.isHorizontalLine()) {
				var b0 = Std.int((c.minY() - eps - glyph.yMin) / bandHeight);
				var b1 = Std.int((c.maxY() + eps - glyph.yMin) / bandHeight);
				if (b0 < 0) b0 = 0;
				if (b1 > nBands - 1) b1 = nBands - 1;
				if (b1 >= 0) for (b in b0...(b1 + 1)) lists[b].push(ci);
			}
			if (!c.isVerticalLine()) {
				var b0 = Std.int((c.minX() - eps - glyph.xMin) / bandWidth);
				var b1 = Std.int((c.maxX() + eps - glyph.xMin) / bandWidth);
				if (b0 < 0) b0 = 0;
				if (b1 > nBands - 1) b1 = nBands - 1;
				if (b1 >= 0) for (b in b0...(b1 + 1)) lists[nBands + b].push(ci);
			}
		}
		for (b in 0...nBands) {
			sortBand(lists[b], curves, true);
			sortBand(lists[nBands + b], curves, false);
		}

		final offsets = new Vector<Int>(headerTexels);
		// only the band header (2 * nBands texels) must stay within one row
		// curve lists wrap via CalcBandLoc in the shader and are aligned not to straddle rows
		if (bandCursorX + headerTexels > BAND_TEX_WIDTH) {
			bandCursorX = 0;
			bandCursorY++;
		}
		var totalBandTexels = placeBands(bandCursorX, lists, offsets);

		var curveBaseTexel = curveCursorY * CURVE_TEX_WIDTH + curveCursorX;
		var endCurveTexel = curveBaseTexel + curveTexels;
		var neededCurveRows = (endCurveTexel + CURVE_TEX_WIDTH - 1) >> 12;

		var bandBaseTexel = bandCursorY * BAND_TEX_WIDTH + bandCursorX;
		var endBandTexel = bandBaseTexel + totalBandTexels;
		var neededBandRows = (endBandTexel + BAND_TEX_WIDTH - 1) >> 12;

		if (neededCurveRows > MAX_TEX_HEIGHT || neededBandRows > MAX_TEX_HEIGHT) {
			evictGlyphCache();
			totalBandTexels = placeBands(0, lists, offsets);
			curveBaseTexel = 0;
			endCurveTexel = curveTexels;
			neededCurveRows = (endCurveTexel + CURVE_TEX_WIDTH - 1) >> 12;
			bandBaseTexel = 0;
			endBandTexel = totalBandTexels;
			neededBandRows = (endBandTexel + BAND_TEX_WIDTH - 1) >> 12;
		}

		if (curveBytes == null || neededCurveRows > curveTexHeight)
			growCurveBytes(neededCurveRows);
		if (bandBytes == null || neededBandRows > bandTexHeight)
			growBandBytes(neededBandRows);

		// curve pairs start on even texels and CURVE_TEX_WIDTH (4096) is even, so a 2-texel
		// curve never straddles a row boundary even when a glyph's curves span multiple rows
		final invEm = 1.0 / unitsPerEm;
		for (i in 0...curves.length) {
			final c = curves[i];
			final t0 = (curveBaseTexel + i * 2) * 16;
			curveBytes.setFloat(t0 + 0, c.p1x * invEm);
			curveBytes.setFloat(t0 + 4, c.p1y * invEm);
			curveBytes.setFloat(t0 + 8, c.p2x * invEm);
			curveBytes.setFloat(t0 + 12, c.p2y * invEm);
			curveBytes.setFloat(t0 + 16, c.p3x * invEm);
			curveBytes.setFloat(t0 + 20, c.p3y * invEm);
			curveBytes.setFloat(t0 + 24, 0);
			curveBytes.setFloat(t0 + 28, 0);
		}
		curveCursorX = endCurveTexel & (CURVE_TEX_WIDTH - 1);
		curveCursorY = endCurveTexel >> 12;

		inline function writeBandTexel(off:Int, x:Int, y:Int) {
			final b = (bandBaseTexel + off) * 8;
			bandBytes.set(b + 0, x & 0xFF);
			bandBytes.set(b + 1, (x >> 8) & 0xFF);
			bandBytes.set(b + 2, y & 0xFF);
			bandBytes.set(b + 3, (y >> 8) & 0xFF);
			bandBytes.set(b + 4, 0);
			bandBytes.set(b + 5, 0);
			bandBytes.set(b + 6, 0);
			bandBytes.set(b + 7, 0);
		}

		for (b in 0...headerTexels) {
			final list = lists[b];
			final cursor = offsets[b];
			writeBandTexel(b, list.length, cursor);
			for (k in 0...list.length) {
				final texel = curveBaseTexel + list[k] * 2;
				writeBandTexel(cursor + k, texel & (CURVE_TEX_WIDTH - 1), texel >> 12);
			}
		}

		glyph.texX = bandCursorX;
		glyph.texY = bandCursorY;
		bandCursorX = endBandTexel & (BAND_TEX_WIDTH - 1);
		bandCursorY = endBandTexel >> 12;
	}

	function uploadAndBindTextures(g:Graphics, pipeline:SlugPipeline):Void {
		final curveEnd = curveCursorY * CURVE_TEX_WIDTH + curveCursorX;
		final bandEnd = bandCursorY * BAND_TEX_WIDTH + bandCursorX;

		// creating either texture can change the active binding, prepare both first
		final curves = SlugAtlasUpload.prepare(curveImage, curveBytes, RGBA128, CURVE_TEX_WIDTH,
			curveTexHeight, uploadedCurves, curveEnd);
		final bands = SlugAtlasUpload.prepare(bandImage, bandBytes, RGBA64U, BAND_TEX_WIDTH,
			bandTexHeight, uploadedBands, bandEnd);

		g.setTexture(pipeline.curves, curves);
		if (curves == curveImage)
			SlugAtlasUpload.updateBound(curveBytes, RGBA128, CURVE_TEX_WIDTH, uploadedCurves, curveEnd);
		g.setTexture(pipeline.bands, bands);
		if (bands == bandImage)
			SlugAtlasUpload.updateBound(bandBytes, RGBA64U, BAND_TEX_WIDTH, uploadedBands, bandEnd);

		curveImage = curves;
		bandImage = bands;
		uploadedCurves = curveEnd;
		uploadedBands = bandEnd;
		texturesDirty = false;
	}
}

class SlugBatch {
	public var vb:VertexBuffer = null;
	public var ib:IndexBuffer = null;
	public var cap:Int = 0;
	public var quadCount:Int = 0;
	public var bufferStart:Int = 0;
	public var vertices:Float32Array = null;
	public var g:Graphics = null;
	public var font:SlugFont = null;
	public var pipeline:SlugPipeline;
	public final gradColors:Array<Int> = [for (_ in 0...8) 0];
	public var gradCount = 0;

	public function new() {}

	public function reset():Void {
		quadCount = 0;
		vertices = null;
		g = null;
		font = null;
		pipeline = null;
		gradCount = 0;
	}
}
