// ===================================================
// Reference pixel shader for the Slug algorithm.
// SPDX-License-Identifier: MIT
// Copyright 2017, by Eric Lengyel.
// GLSL port for Kha.
// ===================================================

#version 450

// The curve and band textures use a fixed width of 4096 texels.
#define kLogBandTextureWidth 12

#define TexelLoad2D(s, c) texelFetch((s), (c), 0)

in vec4 vColor;
in vec2 vTexcoord;
flat in vec4 vBanding;
flat in ivec4 vGlyph;
in float vGrad;

// float4 control-point texture (RGBA32F / RGBA128)
uniform sampler2D curveTexture;
// uint4 band-data texture (RGBA16UI / RGBA64U)
uniform usampler2D bandTexture;

uniform vec4 slug_gradient[8];
uniform int slug_gradient_count;

out vec4 fragColor;

uint CalcRootCode(float y1, float y2, float y3)
{
	// Calculate the root eligibility code for a sample-relative quadratic Bezier curve.
	// Extract the signs of the y coordinates of the three control points.
	uint i1 = floatBitsToUint(y1) >> 31u;
	uint i2 = floatBitsToUint(y2) >> 30u;
	uint i3 = floatBitsToUint(y3) >> 29u;

	uint shift = (i2 & 2u) | (i1 & ~2u);
	shift = (i3 & 4u) | (shift & ~4u);

	// Eligibility is returned in bits 0 and 8.
	return ((0x2E74u >> shift) & 0x0101u);
}

vec2 SolveHorizPoly(vec4 p12, vec2 p3)
{
	// Solve for the values of t where the curve crosses y = 0.
	vec2 a = p12.xy - p12.zw * 2.0 + p3;
	vec2 b = p12.xy - p12.zw;
	float ra = 1.0 / a.y;
	float rb = 0.5 / b.y;

	float d = sqrt(max(b.y * b.y - a.y * p12.y, 0.0));
	float t1 = (b.y - d) * ra;
	float t2 = (b.y + d) * ra;

	// If the polynomial is nearly linear, then solve -2b t + c = 0.
	if (abs(a.y) < 1.0 / 65536.0) { t1 = p12.y * rb; t2 = t1; }

	// Return the x coordinates where C(t) = 0.
	return vec2((a.x * t1 - b.x * 2.0) * t1 + p12.x, (a.x * t2 - b.x * 2.0) * t2 + p12.x);
}

vec2 SolveVertPoly(vec4 p12, vec2 p3)
{
	vec2 a = p12.xy - p12.zw * 2.0 + p3;
	vec2 b = p12.xy - p12.zw;
	float ra = 1.0 / a.x;
	float rb = 0.5 / b.x;

	float d = sqrt(max(b.x * b.x - a.x * p12.x, 0.0));
	float t1 = (b.x - d) * ra;
	float t2 = (b.x + d) * ra;

	if (abs(a.x) < 1.0 / 65536.0) { t1 = p12.x * rb; t2 = t1; }

	return vec2((a.y * t1 - b.y * 2.0) * t1 + p12.y, (a.y * t2 - b.y * 2.0) * t2 + p12.y);
}

ivec2 CalcBandLoc(ivec2 glyphLoc, uint offset)
{
	// If the offset causes the x coordinate to exceed the texture width, then wrap to the next line.
	ivec2 bandLoc = ivec2(glyphLoc.x + int(offset), glyphLoc.y);
	bandLoc.y += bandLoc.x >> kLogBandTextureWidth;
	bandLoc.x &= (1 << kLogBandTextureWidth) - 1;
	return bandLoc;
}

float CalcCoverage(float xcov, float ycov, float xwgt, float ywgt, int flags)
{
	// Combine coverages from the horizontal and vertical rays using their weights.
	// Absolute values ensure that either winding direction convention works.
	float coverage = max(abs(xcov * xwgt + ycov * ywgt) / max(xwgt + ywgt, 1.0 / 65536.0), min(abs(xcov), abs(ycov)));

	#if defined(SLUG_EVENODD)
		if ((flags & 0x1000) == 0)
		{
	#endif
			// Nonzero fill rule.
			coverage = clamp(coverage, 0.0, 1.0);
	#if defined(SLUG_EVENODD)
		}
		else
		{
			// Even-odd fill rule.
			coverage = 1.0 - abs(1.0 - fract(coverage * 0.5) * 2.0);
		}
	#endif

	#if defined(SLUG_WEIGHT)
		coverage = sqrt(coverage);
	#endif

	return coverage;
}

float SlugRender(vec2 renderCoord, vec4 bandTransform, ivec4 glyphData)
{
	int curveIndex;

	// The effective pixel dimensions of the em square are computed
	// independently for x and y directions with texcoord derivatives.
	vec2 emsPerPixel = fwidth(renderCoord);
	vec2 pixelsPerEm = 1.0 / emsPerPixel;

	ivec2 bandMax = glyphData.zw;
	bandMax.y &= 0x00FF;

	// Determine which bands the current pixel lies in.
	ivec2 bandIndex = clamp(ivec2(renderCoord * bandTransform.xy + bandTransform.zw), ivec2(0, 0), bandMax);
	ivec2 glyphLoc = glyphData.xy;

	float xcov = 0.0;
	float xwgt = 0.0;

	// Fetch data for the horizontal band.
	uvec2 hbandData = TexelLoad2D(bandTexture, ivec2(glyphLoc.x + bandIndex.y, glyphLoc.y)).xy;
	ivec2 hbandLoc = CalcBandLoc(glyphLoc, hbandData.y);

	// Loop over all curves in the horizontal band.
	for (curveIndex = 0; curveIndex < int(hbandData.x); curveIndex++)
	{
		ivec2 curveLoc = ivec2(TexelLoad2D(bandTexture, ivec2(hbandLoc.x + curveIndex, hbandLoc.y)).xy);

		// Fetch the three 2D control points for the current curve.
		vec4 p12 = TexelLoad2D(curveTexture, curveLoc) - vec4(renderCoord, renderCoord);
		vec2 p3 = TexelLoad2D(curveTexture, ivec2(curveLoc.x + 1, curveLoc.y)).xy - renderCoord;

		// Early-out: curves are sorted by descending max-x.
		if (max(max(p12.x, p12.z), p3.x) * pixelsPerEm.x < -0.5) break;

		uint code = CalcRootCode(p12.y, p12.w, p3.y);
		if (code != 0u)
		{
			vec2 r = SolveHorizPoly(p12, p3) * pixelsPerEm.x;

			if ((code & 1u) != 0u)
			{
				xcov += clamp(r.x + 0.5, 0.0, 1.0);
				xwgt = max(xwgt, clamp(1.0 - abs(r.x) * 2.0, 0.0, 1.0));
			}

			if (code > 1u)
			{
				xcov -= clamp(r.y + 0.5, 0.0, 1.0);
				xwgt = max(xwgt, clamp(1.0 - abs(r.y) * 2.0, 0.0, 1.0));
			}
		}
	}

	float ycov = 0.0;
	float ywgt = 0.0;

	// Vertical band data follows all horizontal bands, hence + bandMax.y + 1.
	uvec2 vbandData = TexelLoad2D(bandTexture, ivec2(glyphLoc.x + bandMax.y + 1 + bandIndex.x, glyphLoc.y)).xy;
	ivec2 vbandLoc = CalcBandLoc(glyphLoc, vbandData.y);

	for (curveIndex = 0; curveIndex < int(vbandData.x); curveIndex++)
	{
		ivec2 curveLoc = ivec2(TexelLoad2D(bandTexture, ivec2(vbandLoc.x + curveIndex, vbandLoc.y)).xy);
		vec4 p12 = TexelLoad2D(curveTexture, curveLoc) - vec4(renderCoord, renderCoord);
		vec2 p3 = TexelLoad2D(curveTexture, ivec2(curveLoc.x + 1, curveLoc.y)).xy - renderCoord;

		if (max(max(p12.y, p12.w), p3.y) * pixelsPerEm.y < -0.5) break;

		uint code = CalcRootCode(p12.x, p12.z, p3.x);
		if (code != 0u)
		{
			vec2 r = SolveVertPoly(p12, p3) * pixelsPerEm.y;

			if ((code & 1u) != 0u)
			{
				ycov -= clamp(r.x + 0.5, 0.0, 1.0);
				ywgt = max(ywgt, clamp(1.0 - abs(r.x) * 2.0, 0.0, 1.0));
			}

			if (code > 1u)
			{
				ycov += clamp(r.y + 0.5, 0.0, 1.0);
				ywgt = max(ywgt, clamp(1.0 - abs(r.y) * 2.0, 0.0, 1.0));
			}
		}
	}

	return CalcCoverage(xcov, ycov, xwgt, ywgt, glyphData.w);
}

void main()
{
	float coverage = SlugRender(vTexcoord, vBanding, vGlyph);

	// bit 0x2000 marks gradient-filled quads
	// clamp vGrad per pixel to avoid stretching
	vec4 color = vColor;
	if (slug_gradient_count > 0 && (vGlyph.w & 0x2000) != 0) {
		float t = clamp(vGrad, 0.0, 1.0);
		if (slug_gradient_count == 1) {
			color = slug_gradient[0];
		} else {
			float scaledT = t * float(slug_gradient_count - 1);
			int index = int(scaledT);
			float f = fract(scaledT);
			if (index >= slug_gradient_count - 1) {
				color = slug_gradient[slug_gradient_count - 1];
			} else {
				color = mix(slug_gradient[index], slug_gradient[index + 1], f);
			}
		}
	}

	// premultiplied alpha
	float alpha = color.a * coverage;
	fragColor = vec4(color.rgb * alpha, alpha);
}
