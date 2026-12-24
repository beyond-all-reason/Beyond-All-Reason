-- patch: exact affine copy of a source rectangle. Not built from a descriptor: the patch service writes its node
-- directly into the shader program, so only the shader branch lives here.
return {
	name = "patch",
	kindId = 8,
	glsl = {
		helpers = "",
		branch = [==[
					// patch: exact affine copy, original = M * (outPos - Q) + P (see patches.lua)
					vec2 patchOutPos = vec2(prog[base + 4], prog[base + 5]);
					vec2 patchSrcPos = vec2(prog[base + 6], prog[base + 7]);
					mat2 patchMat = matFromRows(prog[base + 8], prog[base + 9], prog[base + 10], prog[base + 11]);
					posA = patchSrcPos + patchMat * (curPos - patchOutPos);
					jacA = patchMat;
					blendA = 1.0;
]==],
	},
}
