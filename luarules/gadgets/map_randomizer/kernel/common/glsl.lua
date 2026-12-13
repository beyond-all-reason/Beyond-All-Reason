-- Common GLSL helpers available to every transform's glsl branch (the head of the assembled shader is built from this
-- text, see core/shader_assemble.lua). Returns the source as one string. The text must never contain the character pair
-- of two closing square brackets (the tests cut shader strings out with a pattern).
-- Needs the uniform `mapInfo` (map width, map depth) declared before it.
return [[
// Builds a mat2 from its rows given in reading order (GLSL matrices are column major).
mat2 matFromRows(float m00, float m01, float m10, float m11) {
	return mat2(m00, m10, m01, m11);
}

// Smoothstep from 0 to 1 over t in [0, 1] (t is clamped).
float smooth01(float t) {
	t = clamp(t, 0.0, 1.0);
	return t * t * (3.0 - 2.0 * t);
}

// Weight (0..1) of the "positive side" of a seam. signedDist < 0 is the positive side; bandWidth is the half width
// of the soft transition (0 = hard edge).
float seamWeight(float signedDist, float bandWidth) {
	if (bandWidth <= 0.0) {
		return signedDist < 0.0 ? 1.0 : 0.0;
	}
	return smooth01((bandWidth - signedDist) / (2.0 * bandWidth));
}

// Wavy offset of a seam: a sum of three sines/cosines of t (the three harmonics are 1x, 3x and 5x frequency).
float waveOffset(float t, float amplitude, float freq, float phase) {
	return amplitude * (
		0.5 * sin(t * freq + phase)
		+ 0.25 * sin(t * freq * 3.0 + phase * 0.5)
		+ 0.25 * cos(t * freq * 5.0 + phase * 1.5)
	);
}

// Derivative of waveOffset with respect to t.
float waveSlope(float t, float amplitude, float freq, float phase) {
	return amplitude * freq * (
		0.5 * cos(t * freq + phase)
		+ 0.75 * cos(t * freq * 3.0 + phase * 0.5)
		- 1.25 * sin(t * freq * 5.0 + phase * 1.5)
	);
}

// Positions outside the map are reflected back inside (the map is mirrored endlessly); flipSign is the sign flip of
// each axis (for the Jacobian).
vec2 foldMapPos(vec2 pos, out vec2 flipSign) {
	vec2 folded = mod(pos, 2.0 * mapInfo.xy);
	flipSign = vec2(1.0);
	if (folded.x > mapInfo.x) {
		folded.x = 2.0 * mapInfo.x - folded.x;
		flipSign.x = -1.0;
	}
	if (folded.y > mapInfo.y) {
		folded.y = 2.0 * mapInfo.y - folded.y;
		flipSign.y = -1.0;
	}
	return folded;
}

// One axis of a step's out-of-bounds rule (mode 0 = none, 1 = mirror, 2 = repeat, see Transform:program): a position
// outside [0, size] is reflected or wrapped back in; flip is -1 where it was reflected an odd number of times.
float edgeFoldAxis(float u, float size, int mode, out float flip) {
	flip = 1.0;
	if (mode == 0 || (u >= 0.0 && u <= size)) {
		return u;
	}
	if (mode == 2) {
		return mod(u, size);
	}
	float folded = mod(u, 2.0 * size);
	if (folded > size) {
		folded = 2.0 * size - folded;
		flip = -1.0;
	}
	return folded;
}

// A step's out-of-bounds rule on both axes (edgeX, edgeZ = 0 / 1 / 2): folds the position the step produced and turns
// the step's Jacobian by the reflections, like the Lua walker's foldPoint.
void edgeFold(inout vec2 pos, inout mat2 jac, int edgeX, int edgeZ) {
	float flipX;
	float flipZ;
	pos.x = edgeFoldAxis(pos.x, mapInfo.x, edgeX, flipX);
	pos.y = edgeFoldAxis(pos.y, mapInfo.y, edgeZ, flipZ);
	jac = matFromRows(flipX, 0.0, 0.0, flipZ) * jac;
}
]]
