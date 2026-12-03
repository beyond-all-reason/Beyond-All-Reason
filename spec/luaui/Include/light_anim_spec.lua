-- Map light animation maths: each kind over its cycle, stacking, phase, copies, file form.

local LightAnim = VFS.Include("luaui/Include/light_anim.lua")

local FPS = LightAnim.FPS

local function near(expected, actual, tolerance)
	assert.is_true(math.abs(expected - actual) <= (tolerance or 1e-3), expected .. " ~ " .. actual)
end

local function cone(anim, phase)
	return {
		type = "cone",
		pos = { 100, 50, 200 },
		color = { 1, 0.5, 0.25 },
		brightness = 2,
		pitch = -30,
		yaw = 10,
		anim = LightAnim.normalize(anim),
		phase = phase,
	}
end

-- State at a time in seconds.
local function at(light, seconds)
	local f = seconds * FPS
	local frame = math.floor(f)
	return LightAnim.eval(light, frame, f - frame)
end

describe("light animation", function()
	it("leaves a light without a list as it is", function()
		local s = at(cone(nil), 3.7)
		near(100, s.x)
		near(50, s.y)
		near(200, s.z)
		near(-30, s.pitch)
		near(10, s.yaw)
		near(2, s.brightness)
		near(0.5, s.g)
		local dx, dy, dz = LightAnim.direction(-30, 10)
		near(dx, s.dx)
		near(dy, s.dy)
		near(dz, s.dz)
	end)

	it("aims a cone down and a beam level by default", function()
		local l = { type = "cone", pos = { 0, 0, 0 }, color = { 1, 1, 1 } }
		near(-1, at(l, 0).dy)
		l.type = "beam"
		near(0, at(l, 0).dy)
		near(1, at(l, 0).dz)
	end)

	it("rotates at its speed and keeps turning", function()
		local l = cone({ { kind = "rotate", axis = "yaw", speed = 20 } })
		near(10, at(l, 0).yaw)
		near(10 + 90, at(l, 4.5).yaw)
		near(10 + 180, at(l, 9).yaw)
		near(10, at(l, 18).yaw, 1e-2)
		near(-30, at(l, 4.5).pitch)
	end)

	it("rotates the other way on a negative speed", function()
		local l = cone({ { kind = "rotate", speed = -90 } })
		near(10 - 90, at(l, 1).yaw)
	end)

	it("sweeps as a sine around the rest angle", function()
		local l = cone({ { kind = "sweep", axis = "pitch", amount = 45, period = 6 } })
		near(-30, at(l, 0).pitch)
		near(-30 + 45, at(l, 1.5).pitch)
		near(-30, at(l, 3).pitch)
		near(-30 - 45, at(l, 4.5).pitch)
		near(-30, at(l, 6).pitch, 1e-2)
		near(10, at(l, 1.5).yaw)
	end)

	it("moves there and back along a line", function()
		local l = cone({ { kind = "move", to = { 300, 40, -100 }, period = 8 } })
		near(100, at(l, 0).x)
		near(250, at(l, 2).x)
		near(400, at(l, 4).x)
		near(90, at(l, 4).y)
		near(100, at(l, 4).z)
		near(250, at(l, 6).x)
		near(100, at(l, 8).x, 1e-2)
	end)

	it("floats as a sine on each axis that has a rate", function()
		local l = cone({ { kind = "float", rate = { 0.25, 0, 0.125 }, reach = 40 } })
		near(100, at(l, 0).x)
		near(140, at(l, 1).x)
		near(100, at(l, 2).x)
		near(60, at(l, 3).x)
		near(50, at(l, 1).y)
		near(200 + 40, at(l, 2).z)
		l.phase = 1 / 64
		near(140, at(l, 0).x)
	end)

	it("hands a point light that only floats to the shader", function()
		local float = { { kind = "float", rate = { 0.25, 0, 0.125 }, reach = 40 } }
		local p = cone(float, 0.5)
		assert.is_nil(LightAnim.shaderFloat(p))
		p.type = "point"
		local rx, ry, rz, reach, spawn = LightAnim.shaderFloat(p)
		assert.are.same({ 0.25, 0, 0.125, 40, -960 }, { rx, ry, rz, reach, spawn })
		-- the shader's own formula gives what eval gives
		local frame = 77
		near(100 + reach * math.sin((frame - spawn) * 0.2094395 * rx), LightAnim.eval(p, frame, 0).x)
		p.anim = LightAnim.normalize({ float[1], { kind = "pulse" } })
		assert.is_nil(LightAnim.shaderFloat(p))
		p.anim = nil
		assert.is_nil(LightAnim.shaderFloat(p))
	end)

	it("pulses brightness down by its amount", function()
		local l = cone({ { kind = "pulse", amount = 0.5, period = 2 } })
		near(2, at(l, 0).brightness)
		near(1.5, at(l, 0.5).brightness)
		near(1, at(l, 1).brightness)
		near(2, at(l, 2).brightness, 1e-2)
	end)

	it("flickers inside its amount and repeats for the same time", function()
		local l = cone({ { kind = "flicker", amount = 0.3, speed = 8 } })
		local low, high = 2, 0
		for i = 0, 200 do
			local b = at(l, i * 0.037).brightness
			low, high = math.min(low, b), math.max(high, b)
		end
		assert.is_true(low >= 2 * 0.7 - 1e-6)
		assert.is_true(high <= 2 + 1e-6)
		assert.is_true(high - low > 0.2)
		assert.are.equal(at(l, 12.3).brightness, at(l, 12.3).brightness)
	end)

	it("fades to its second colour and back", function()
		local l = cone({ { kind = "color", to = { 0, 1, 1 }, period = 4 } })
		near(1, at(l, 0).r)
		near(0.5, at(l, 1).r)
		near(0, at(l, 2).r)
		near(1, at(l, 2).g)
		near(1, at(l, 2).b)
		near(1, at(l, 4).r, 1e-2)
	end)

	it("blinks on its schedule", function()
		local l = cone({ { kind = "blink", on = 1, off = 3 } })
		near(2, at(l, 0.5).brightness)
		near(0, at(l, 1.5).brightness)
		near(0, at(l, 3.9).brightness)
		near(2, at(l, 4.5).brightness)
	end)

	it("stacks kinds", function()
		local l = cone({
			{ kind = "rotate", axis = "yaw", speed = 20 },
			{ kind = "sweep", axis = "yaw", amount = 45, period = 6 },
			{ kind = "pulse", amount = 0.5, period = 2 },
			{ kind = "blink", on = 1, off = 3 },
		})
		local s = at(l, 0.5)
		near(10 + 10 + 45 * math.sin(math.pi / 6), s.yaw)
		near(2 * 0.75, s.brightness)
		near(0, at(l, 1.5).brightness)
	end)

	it("shifts every kind by the phase", function()
		local l = cone({
			{ kind = "sweep", axis = "yaw", amount = 45, period = 6 },
			{ kind = "pulse", amount = 0.5, period = 2 },
		}, 0.25)
		near(10 + 45, at(l, 0).yaw)
		near(1.5, at(l, 0).brightness)
	end)

	it("keeps its precision late in a long game", function()
		local l = cone({ { kind = "sweep", axis = "yaw", amount = 45, period = 6 } })
		local frame = 6 * FPS * 20000
		near(10 + 45, LightAnim.eval(l, frame + 45, 0).yaw)
	end)

	it("drops what it does not know and clamps the rest", function()
		assert.is_nil(LightAnim.normalize(nil))
		assert.is_nil(LightAnim.normalize({}))
		assert.is_nil(LightAnim.normalize({ { kind = "wobble" }, { kind = "rotate", axis = "roll" }, "x" }))
		local a = LightAnim.normalize({
			{ kind = "sweep", period = 0 },
			{ kind = "pulse", amount = 7 },
			{ kind = "move", to = { 5 } },
			{ kind = "blink", on = 0, off = 0 },
		})
		assert.are.equal("yaw", a[1].axis)
		assert.are.equal(45, a[1].amount)
		assert.is_true(a[1].period > 0)
		assert.are.equal(1, a[2].amount)
		assert.are.same({ 5, 0, 0 }, a[3].to)
		assert.is_true(a[4].on > 0)
	end)

	it("wraps the phase into one cycle", function()
		assert.is_nil(LightAnim.normalizePhase(nil))
		assert.is_nil(LightAnim.normalizePhase(2))
		near(0.25, LightAnim.normalizePhase(1.25))
		near(0.75, LightAnim.normalizePhase(-0.25))
	end)

	it("turns a mirror copy the other way and turns a move with the copy", function()
		local a = LightAnim.normalize({
			{ kind = "rotate", axis = "yaw", speed = 20 },
			{ kind = "sweep", axis = "pitch", amount = 30, period = 4 },
			{ kind = "sweep", axis = "yaw", amount = 30, period = 4 },
			{ kind = "move", to = { 100, 10, 0 }, period = 8 },
		})
		local m = LightAnim.transformed(a, -1, 0, 0, 1)
		assert.are.equal(-20, m[1].speed)
		assert.are.equal(30, m[2].amount)
		assert.are.equal(-30, m[3].amount)
		assert.are.same({ -100, 10, 0 }, m[4].to)

		local q = LightAnim.transformed(a, 0, -1, 1, 0)
		assert.are.equal(20, q[1].speed)
		assert.are.same({ 0, 10, 100 }, q[4].to)
		assert.are.equal(20, a[1].speed)
	end)

	it("starts a look still and steady, with no list", function()
		local look = LightAnim.newLook()
		assert.are.equal("still", look.motion)
		assert.are.equal("steady", look.glow)
		assert.is_nil(LightAnim.lookAnim(look, 0, "cone"))
		assert.are.equal(0, #LightAnim.lookSliders(look, "motion"))
	end)

	it("turns a look into one motion and one glow", function()
		local look = LightAnim.newLook()
		assert.is_true(LightAnim.setLook(look, "motion", "scanner"))
		assert.is_true(LightAnim.setLook(look, "glow", "pulse"))
		assert.is_false(LightAnim.setLook(look, "motion", "wobble"))
		look.scanAngle, look.scanCycle, look.pulseDepth = 60, 4, 80
		assert.are.same({
			{ kind = "sweep", axis = "yaw", amount = 60, period = 4 },
			{ kind = "pulse", amount = 0.8, period = 2 },
		}, LightAnim.lookAnim(look, 0, "cone"))

		LightAnim.setLook(look, "motion", "lighthouse")
		LightAnim.setLook(look, "glow", "flicker")
		local a = LightAnim.lookAnim(look, 0, "beam")
		assert.are.same({ kind = "rotate", axis = "yaw", speed = 20 }, a[1])
		assert.are.equal("flicker", a[2].kind)
	end)

	it("gives a point light no aim to turn, and drifts along the yaw", function()
		local look = LightAnim.newLook()
		LightAnim.setLook(look, "motion", "lighthouse")
		assert.is_nil(LightAnim.lookAnim(look, 0, "point"))
		LightAnim.setLook(look, "motion", "drift")
		local to = LightAnim.lookAnim(look, 90, "point")[1].to
		near(300, to[1])
		near(0, to[3])
	end)

	it("makes the float look a level wander", function()
		local look = LightAnim.newLook()
		LightAnim.setLook(look, "motion", "float")
		local a = LightAnim.lookAnim(look, 0, "point")
		assert.are.same({ { kind = "float", rate = { 0.125, 0, 0.089 }, reach = 60 } }, a)
		assert.is_not_nil(LightAnim.shaderFloat({ type = "point", anim = a }))
	end)

	it("maps its sliders both ways inside their range", function()
		local look = LightAnim.newLook()
		for _, group in ipairs({ "motion", "glow" }) do
			for _, name in ipairs(group == "motion" and LightAnim.MOTIONS or LightAnim.GLOWS) do
				LightAnim.setLook(look, group, name)
				for _, s in ipairs(LightAnim.lookSliders(look, group)) do
					assert.are.equal(s.min, LightAnim.sliderValue(s, 0))
					assert.are.equal(s.max, LightAnim.sliderValue(s, 1000))
					near(s.default, LightAnim.sliderValue(s, LightAnim.sliderPos(s, s.default)), (s.max - s.min) / 400)
					assert.are.equal(s.default, look[s.key])
				end
			end
		end
		LightAnim.setLook(look, "motion", "scanner")
		assert.are.equal("6.0 s", LightAnim.valueText(LightAnim.lookSliders(look, "motion")[1], 6))
	end)

	it("writes a list that reads back the same", function()
		local a = LightAnim.normalize({
			{ kind = "rotate", axis = "pitch", speed = -12.5 },
			{ kind = "sweep", axis = "yaw", amount = 45, period = 6 },
			{ kind = "move", to = { 300, 0, -0.125 }, period = 8 },
			{ kind = "float", rate = { 0.125, 0, 0.089 }, reach = 60 },
			{ kind = "pulse", amount = 0.5, period = 2 },
			{ kind = "flicker", amount = 0.3, speed = 8 },
			{ kind = "color", to = { 1, 0.3, 0.1 }, period = 4 },
			{ kind = "blink", on = 1, off = 3 },
		})
		local text = LightAnim.format(a)
		assert.are.equal(
			'{ kind = "sweep", axis = "yaw", amount = 45, period = 6 }',
			LightAnim.format({ a[2] }):sub(3, -3)
		)
		local back = LightAnim.normalize(assert(loadstring("return " .. text))())
		assert.are.same(a, back)
		assert.are.equal(text, LightAnim.format(back))
	end)
end)
