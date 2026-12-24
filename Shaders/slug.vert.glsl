// ===================================================
// Reference vertex shader for the Slug algorithm.
// SPDX-License-Identifier: MIT OR Apache-2.0
// Copyright 2017, by Eric Lengyel.
// GLSL port for Kha.
// ===================================================

#version 450

// Per-vertex inputs (see the original HLSL for layout details):
//   pos.xy = object-space vertex coordinates.
//   pos.zw = object-space normal vector.
//   tex.xy = em-space sample coordinates.
//   tex.z  = location of glyph data in band texture (uint bits, packed x|y).
//   tex.w  = max band indexes and flags (uint bits).
//   jac    = inverse Jacobian matrix entries (00, 01, 10, 11).
//   bnd    = (band scale x, band scale y, band offset x, band offset y).
//   col    = vertex color (rgba).
//   grad   = gradient stop interpolation parameter.

in vec4 pos;
in vec4 tex;
in vec4 jac;
in vec4 bnd;
in vec4 col;
in float grad;

uniform mat4 slug_matrix;
uniform vec4 slug_viewport;    // viewport dimensions, in pixels

out vec4 vColor;
out vec2 vTexcoord;
flat out vec4 vBanding;
flat out ivec4 vGlyph;
out float vGrad;

const float kSlugZ = -5.0;

void SlugUnpack(vec4 tex_, vec4 bnd_, out vec4 vbnd, out ivec4 vgly)
{
	uvec2 g = floatBitsToUint(tex_.zw);
	vgly = ivec4(int(g.x & 0xFFFFu), int(g.x >> 16u), int(g.y & 0xFFFFu), int(g.y >> 16u));
	vbnd = bnd_;
}

vec2 SlugDilate(vec4 pos_, vec4 tex_, vec4 jac_, vec4 m0, vec4 m1, vec4 m3, vec2 dim, out vec2 vpos)
{
	vec2 n = normalize(pos_.zw);
	float s = dot(m3.xy, pos_.xy) + m3.w;
	float t = dot(m3.xy, n);

	float u = (s * dot(m0.xy, n) - t * (dot(m0.xy, pos_.xy) + m0.w)) * dim.x;
	float v = (s * dot(m1.xy, n) - t * (dot(m1.xy, pos_.xy) + m1.w)) * dim.y;

	float s2 = s * s;
	float st = s * t;
	float uv = u * u + v * v;
	vec2 d = pos_.zw * (s2 * (st + sqrt(uv)) / (uv - st * st));

	vpos = pos_.xy + d;
	return vec2(tex_.x + dot(d, jac_.xy), tex_.y + dot(d, jac_.zw));
}

void main()
{
	vec2 p;

	// skip dilation when normal is zero
	if (dot(pos.zw, pos.zw) < 1e-6) {
		p = pos.xy;
		vTexcoord = tex.xy;
	} else {
		// fold kSlugZ into column 3 so SlugDilate matches gl_Position
		vec4 m0 = vec4(slug_matrix[0].x, slug_matrix[1].x, slug_matrix[2].x, slug_matrix[3].x + kSlugZ * slug_matrix[2].x);
		vec4 m1 = vec4(slug_matrix[0].y, slug_matrix[1].y, slug_matrix[2].y, slug_matrix[3].y + kSlugZ * slug_matrix[2].y);
		vec4 m3 = vec4(slug_matrix[0].w, slug_matrix[1].w, slug_matrix[2].w, slug_matrix[3].w + kSlugZ * slug_matrix[2].w);
		vTexcoord = SlugDilate(pos, tex, jac, m0, m1, m3, slug_viewport.xy, p);
	}

	// Apply MVP matrix to dilated vertex position.
	gl_Position = slug_matrix * vec4(p, kSlugZ, 1.0);

	// Unpack or pass through remaining vertex data.
	SlugUnpack(tex, bnd, vBanding, vGlyph);
	vColor = col;
	vGrad = grad;
}
