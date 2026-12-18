class_name VoiceFxProcessor
extends RefCounted

## Stateless offline processing. All time constants are in seconds, independent
## of the device mix rate. No effect modifies the source or appends a tail.
const PRESETS: Array[String] = [
	"Clean", "Phone / Radio", "Megaphone", "Muffled / Underwater",
	"Cave / Reverb", "High Pitch", "Deep Pitch", "Crispy 360 Mic",
]


static func process(wav: AudioStreamWAV, preset: String) -> AudioStreamWAV:
	if preset == "Clean" or not is_instance_valid(wav) or preset not in PRESETS:
		return wav
	if wav.format != AudioStreamWAV.FORMAT_16_BITS or wav.mix_rate <= 0:
		return wav
	var data := wav.data
	var stride := 4 if wav.stereo else 2
	if data.is_empty() or data.size() % stride != 0:
		return wav
	var rate := float(wav.mix_rate)
	match preset:
		"Phone / Radio":
			_bandpass(data, stride, rate, 420.0, 2900.0, false, false)
		"Megaphone":
			_bandpass(data, stride, rate, 650.0, 2700.0, true, false)
		"Crispy 360 Mic":
			_bandpass(data, stride, rate, 390.0, 2450.0, false, true)
		"Muffled / Underwater":
			_underwater(data, stride, rate)
		"Cave / Reverb":
			_cave(data, stride, rate)
		"High Pitch":
			_shift_pitch(data, stride, rate, 1.30)
		"Deep Pitch":
			_shift_pitch(data, stride, rate, 0.76)
	var out := AudioStreamWAV.new()
	out.format = wav.format
	out.stereo = wav.stereo
	out.mix_rate = wav.mix_rate
	out.loop_mode = wav.loop_mode
	out.loop_begin = wav.loop_begin
	out.loop_end = wav.loop_end
	out.data = data
	return out


static func _bandpass(data: PackedByteArray, stride: int, rate: float, low_hz: float,
		high_hz: float, megaphone: bool, crush: bool) -> void:
	var hp := exp(-TAU * low_hz / rate)
	var lp := 1.0 - exp(-TAU * high_hz / rate)
	var dc_cut := 1.0 - exp(-TAU * 90.0 / rate)
	var delay := maxi(1, roundi(rate * 0.035)) * stride
	var drive_bias := tanh(0.22)
	for channel in range(0, stride, 2):
		var low := 0.0
		var mid := 0.0
		var dc := 0.0
		var phase := rate
		var held := 0
		# A local seed makes A/B and re-rendering deterministic without affecting gameplay RNG.
		var seed := 7919
		for i in range(channel, data.size(), stride):
			var x := data.decode_s16(i) / 32768.0
			low = x + hp * (low - x)
			mid += lp * (x - low - mid)
			if crush:
				# Fractional sample-and-hold keeps the effective rate near 7.5 kHz
				# even when the device rate isn't an integer multiple of it.
				if phase >= rate:
					phase -= rate
					held = clampi(roundi(tanh(mid * 8.0) * 44.0), -32, 31) * 1024
				phase += minf(rate, 7500.0)
				data.encode_s16(i, held)
				continue
			var y: float
			if megaphone:
				var driven := tanh(4.8 * mid + 0.22) - drive_bias
				dc += dc_cut * (driven - dc)
				y = (driven - dc) * 0.80
				if i >= delay:
					y += data.decode_s16(i - delay) * (0.14 / 32768.0)
			else:
				seed = (1664525 * seed + 1013904223) & 0xffffffff
				var hiss := (seed / 2147483648.0 - 1.0) * 0.0009
				y = tanh(mid * 1.8) * 0.86 + hiss
			data.encode_s16(i, clampi(roundi(y * 32768.0), -32768, 32767))


static func _underwater(data: PackedByteArray, stride: int, rate: float) -> void:
	# Two-pole Butterworth low-pass, transposed direct form II.
	var k := tan(PI * minf(520.0 / rate, 0.45))
	var norm := 1.0 / (1.0 + sqrt(2.0) * k + k * k)
	var b0 := k * k * norm
	var a1 := 2.0 * (k * k - 1.0) * norm
	var a2 := (1.0 - sqrt(2.0) * k + k * k) * norm
	for channel in range(0, stride, 2):
		var z1 := 0.0
		var z2 := 0.0
		for i in range(channel, data.size(), stride):
			var input := data.decode_s16(i) * (b0 / 32768.0)
			var y := input + z1
			z1 = 2.0 * input + z2 - a1 * y
			z2 = input - a2 * y
			data.encode_s16(i, roundi(tanh(y * 1.45) * 29300.0))


static func _cave(data: PackedByteArray, stride: int, rate: float) -> void:
	# Non-harmonic parallel combs. Shorter paths recirculate less attenuated
	# audio per bounce, for roughly the same decay time in seconds.
	var tap_a := maxi(1, roundi(rate * 0.0413))
	var tap_b := maxi(1, roundi(rate * 0.0737))
	var tap_c := maxi(1, roundi(rate * 0.1091))
	var tap_d := maxi(1, roundi(rate * 0.1477))
	var damp := 1.0 - exp(-TAU * 4000.0 / rate)
	var tail := maxi(1, roundi(rate * 0.008)) * stride
	for channel in range(0, stride, 2):
		var a := PackedFloat32Array()
		var b := PackedFloat32Array()
		var c := PackedFloat32Array()
		var d := PackedFloat32Array()
		a.resize(tap_a)
		b.resize(tap_b)
		c.resize(tap_c)
		d.resize(tap_d)
		var fa := 0.0
		var fb := 0.0
		var fc := 0.0
		var fd := 0.0
		var frame := 0
		for i in range(channel, data.size(), stride):
			var x := data.decode_s16(i) / 32768.0
			var ia := frame % tap_a
			var ib := frame % tap_b
			var ic := frame % tap_c
			var id := frame % tap_d
			fa += damp * (a[ia] - fa)
			fb += damp * (b[ib] - fb)
			fc += damp * (c[ic] - fc)
			fd += damp * (d[id] - fd)
			a[ia] = x + fa * 0.84
			b[ib] = x + fb * 0.74
			c[ic] = x + fc * 0.64
			d[id] = x + fd * 0.55
			var wet := (fa + fb + fc + fd) * 0.20
			if data.size() - i <= tail:
				wet *= float(data.size() - i + channel - stride) / tail
			var y := 0.82 * x + wet
			if absf(y) > 0.85:
				y = signf(y) * (0.85 + 0.15 * tanh((absf(y) - 0.85) / 0.15))
			data.encode_s16(i, clampi(roundi(y * 32768.0), -32768, 32767))
			frame += 1


## Waveform-similarity overlap-add. Resample inside each grain, then move
## the next grain back to the source timeline near a matching phase. The
## same offsets and raised-cosine windows apply to both stereo channels.
static func _shift_pitch(data: PackedByteArray, stride: int, rate: float, ratio: float) -> void:
	var frames := floori(float(data.size()) / stride)
	if frames < 2:
		return
	# A multiple of 50 keeps both 1.30 and 0.76 hops on exact sample boundaries.
	var hop := mini(maxi(1, roundi(rate * 0.022 / 50.0)) * 50, frames)
	var advance := roundi(hop * ratio)
	var radius := mini(roundi(rate * 0.0055), floori(hop * 0.3))
	var coarse_step := maxi(1, roundi(rate / 8000.0))
	var pad := 2 * hop + 2
	var src := PackedByteArray()
	src.resize(pad * stride)
	src.append_array(data)
	src.resize((frames + 2 * pad) * stride)
	var blend := PackedFloat32Array()
	blend.resize(hop)
	for j in hop:
		blend[j] = 0.5 - 0.5 * cos(PI * float(j) / hop)

	var outgoing := pad
	for block in range(0, frames, hop):
		var nominal := pad + block + hop - advance
		var incoming := _match_grain(src, stride, outgoing, nominal, radius, coarse_step, advance)
		for j in mini(hop, frames - block):
			var pos := j * ratio
			var whole := floori(pos)
			var frac := pos - whole
			var ia := (outgoing + whole) * stride
			var ib := (incoming + whole) * stride
			var dest := (block + j) * stride
			for channel in range(0, stride, 2):
				var a := lerpf(src.decode_s16(ia + channel), src.decode_s16(ia + channel + stride), frac)
				var b := lerpf(src.decode_s16(ib + channel), src.decode_s16(ib + channel + stride), frac)
				data.encode_s16(dest + channel, roundi(lerpf(a, b, blend[j])))
		outgoing = incoming + advance


static func _match_grain(src: PackedByteArray, stride: int, reference: int,
		nominal: int, radius: int, step: int, span: int) -> int:
	if radius < 2:
		return nominal
	# Compare the loudest channel near the centre, where both grains are
	# audible. Search sparsely first, then refine to one sample.
	var first := floori(span * 0.25)
	var last := floori(span * 0.75)
	var skip := maxi(1, floori(span / 96.0))
	var channel := 0
	if stride == 4:
		var balance := 0
		for i in range(first, last, skip):
			var p := (reference + i) * stride
			balance += absi(src.decode_s16(p + 2)) - absi(src.decode_s16(p))
		if balance > 0:
			channel = 2
	var best := nominal
	var best_cost := INF
	var start := -radius
	var end := radius
	for pass_index in 2:
		for offset in range(start, end + 1, step):
			var diff := 0.0
			var energy := 1.0
			for i in range(first, last, skip):
				var a := float(src.decode_s16((reference + i) * stride + channel))
				var b := float(src.decode_s16((nominal + offset + i) * stride + channel))
				diff += (a - b) * (a - b)
				energy += a * a + b * b
			var cost := diff / energy + 0.08 * float(offset * offset) / (radius * radius)
			if cost < best_cost:
				best = nominal + offset
				best_cost = cost
		if step == 1:
			break
		start = maxi(-radius, best - nominal - step)
		end = mini(radius, best - nominal + step)
		step = 1
	return best
