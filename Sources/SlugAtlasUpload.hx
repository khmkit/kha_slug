package;

import haxe.io.Bytes;
#if (kha_html5 && kha_webgl && !kha_html5worker)
import js.html.webgl.GL;
import js.html.webgl.GL2;
import js.lib.Float32Array;
import js.lib.Uint16Array;
#end
import kha.Image;
#if (kha_html5 && kha_webgl && !kha_html5worker)
import kha.SystemImpl;
#end
import kha.graphics4.TextureFormat;

#if (kha_cpp && kha_opengl)
@:cppFileCode("
// older khamake versions can define kha_opengl for Vulkan builds on Android and Linux
#ifdef KINC_OPENGL
#include <kinc/global.h>
#include <kinc/backend/graphics4/ogl.h>
static constexpr bool slugHasOpenGL = true;
#else
static constexpr bool slugHasOpenGL = false;
#endif
")
#end
@:allow(SlugFont)
@:noCompletion
class SlugAtlasUpload {
	static function supportsRegions():Bool {
		#if (kha_cpp && kha_opengl)
		return untyped __cpp__("slugHasOpenGL");
		#elseif (kha_html5 && kha_webgl && !kha_html5worker)
		return SystemImpl.gl2;
		#else
		return false;
		#end
	}

	// new and resized atlases always receive a complete copy
	static function prepare(image:Image, data:Bytes, format:TextureFormat, width:Int,
		height:Int, start:Int, end:Int):Image {
		final partial = supportsRegions();
		final resize = image == null || image.height != height;
		if (!resize && (partial || start >= end)) return image;

		#if (kha_cpp && kha_direct3d11)
		// Kinc creates RGBA128 with DEFAULT usage, which cannot be mapped with WRITE_DISCARD
		final fromBytes = format == RGBA128;
		#else
		final fromBytes = partial;
		#end
		if (image != null && (resize || fromBytes)) image.unload();
		if (fromBytes) return Image.fromBytes(data, width, height, format);
		if (resize) image = Image.create(width, height, format);
		#if !kha_node
		image.lock().blit(0, data, 0, data.length);
		image.unlock();
		#end
		return image;
	}

	// call immediately after g.setTexture on an existing Slug atlas, positions are in texels
	static function updateBound(data:Bytes, format:TextureFormat, width:Int, start:Int, end:Int):Void {
		#if ((kha_html5 && kha_webgl && !kha_html5worker) || (kha_cpp && kha_opengl))
		if (start >= end || !supportsRegions()) return;
		// a wrapped range spans full rows so that a single upload is contiguous
		final y = Std.int(start / width);
		final rows = Std.int((end - 1) / width) + 1 - y;
		final x = rows == 1 ? start % width : 0;
		final cols = rows == 1 ? end - start : width;
		final curves = format == RGBA128;
		final offset = (y * width + x) * (curves ? 16 : 8);
		#if (kha_cpp && kha_opengl)
		uploadGL(data, offset, x, y, cols, rows, curves);
		#else
		final gl = SystemImpl.gl;
		final count = cols * rows * 4;
		if (curves) {
			final pixels = new Float32Array(data.getData(), offset, count);
			gl.texSubImage2D(GL.TEXTURE_2D, 0, x, y, cols, rows, GL.RGBA, GL.FLOAT, pixels);
		} else {
			final pixels = new Uint16Array(data.getData(), offset, count);
			gl.texSubImage2D(GL.TEXTURE_2D, 0, x, y, cols, rows, GL2.RGBA_INTEGER, GL.UNSIGNED_SHORT, pixels);
		}
		#end
		#end
	}

	#if (kha_cpp && kha_opengl)
	@:functionCode("
		#ifdef KINC_OPENGL
		const GLenum rgbaInteger = 0x8D99; // GL_RGBA_INTEGER
		glTexSubImage2D(GL_TEXTURE_2D, 0, x, y, width, height, curves ? GL_RGBA : rgbaInteger,
		                curves ? GL_FLOAT : GL_UNSIGNED_SHORT, data->b->Pointer() + offset);
		glCheckErrors();
		#endif
	")
	static function uploadGL(data:Bytes, offset:Int, x:Int, y:Int, width:Int, height:Int, curves:Bool):Void {}
	#end
}
