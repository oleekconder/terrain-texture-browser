@tool
extends RefCounted
## Guesses what each image of a PBR set is (colour, normal, height, AO, roughness, packed mask...)
## from the pixels alone, for files whose names say nothing.
## Port of analyze/mapclass.py, tuned on ~12 000 sets (about 95-99% per map type).

const SIZE := 256

## Results stay valid while the files do not change: path -> {mtime, kind...}
static var _cache := {}


## Loads an image and brings it to SIZE x SIZE RGBA8. Returns null on failure.
static func _load_small(path: String) -> Image:
	var img := Image.load_from_file(ProjectSettings.globalize_path(path))
	if img == null or img.is_empty():
		return null
	if img.is_compressed():
		img.decompress()
	if img.get_format() != Image.FORMAT_RGBA8:
		img.convert(Image.FORMAT_RGBA8)
	while img.get_width() >= SIZE * 2 and img.get_height() >= SIZE * 2:
		img.shrink_x2()
	if img.get_width() != SIZE or img.get_height() != SIZE:
		img.resize(SIZE, SIZE, Image.INTERPOLATE_BILINEAR)
	return img


## Per-image statistics. Also returns the grey channel ("gray") for the set-level checks.
static func _features(img: Image) -> Dictionary:
	var d := img.get_data()
	var n := SIZE * SIZE
	var gray := PackedFloat32Array()
	gray.resize(n)
	var hist := PackedInt32Array()
	hist.resize(766)
	var sr := 0.0; var sg := 0.0; var sb := 0.0
	var sr2 := 0.0; var sg2 := 0.0; var sb2 := 0.0
	var schroma := 0.0; var sbin := 0
	var snl := 0.0; var snl2 := 0.0
	for i: int in n:
		var o := i * 4
		var r := d[o] / 255.0
		var g := d[o + 1] / 255.0
		var b := d[o + 2] / 255.0
		sr += r; sg += g; sb += b
		sr2 += r * r; sg2 += g * g; sb2 += b * b
		schroma += maxf(r, maxf(g, b)) - minf(r, minf(g, b))
		var gv := (r + g + b) / 3.0
		gray[i] = gv
		hist[d[o] + d[o + 1] + d[o + 2]] += 1
		if gv < 0.06 or gv > 0.94:
			sbin += 1
		var nx := r * 2.0 - 1.0; var ny := g * 2.0 - 1.0; var nz := b * 2.0 - 1.0
		var nl := sqrt(nx * nx + ny * ny + nz * nz)
		snl += nl; snl2 += nl * nl
	var f := {}
	f.mean_r = sr / n; f.mean_g = sg / n; f.mean_b = sb / n
	f.ch_std = [sqrt(maxf(sr2 / n - f.mean_r * f.mean_r, 0.0)),
			sqrt(maxf(sg2 / n - f.mean_g * f.mean_g, 0.0)),
			sqrt(maxf(sb2 / n - f.mean_b * f.mean_b, 0.0))]
	f.chroma = schroma / n
	f.binary = float(sbin) / n
	f.nlen_mean = snl / n
	f.nlen_std = sqrt(maxf(snl2 / n - f.nlen_mean * f.nlen_mean, 0.0))
	var gm := 0.0
	for v: float in gray:
		gm += v
	gm /= n
	var gv2 := 0.0; var g3 := 0.0
	for v: float in gray:
		var t := v - gm
		gv2 += t * t
		g3 += t * t * t
	var gstd := sqrt(gv2 / n)
	f.gmean = gm
	f.gstd = gstd
	f.skew = (g3 / n) / (gstd * gstd * gstd + 1e-9)
	f.p05 = _percentile(hist, n, 0.05)
	f.p50 = _percentile(hist, n, 0.50)
	f.p95 = _percentile(hist, n, 0.95)
	# detail: how much of the variation is pixel-level noise (laplacian) - heights are smooth
	var ls := 0.0; var ls2 := 0.0
	for y: int in SIZE:
		var yu := ((y + SIZE - 1) % SIZE) * SIZE
		var yd := ((y + 1) % SIZE) * SIZE
		var row := y * SIZE
		for x: int in SIZE:
			var xl := (x + SIZE - 1) % SIZE
			var xr := (x + 1) % SIZE
			var lap := 4.0 * gray[row + x] - gray[yu + x] - gray[yd + x] - gray[row + xl] - gray[row + xr]
			ls += lap; ls2 += lap * lap
	var lm := ls / n
	f.detail = sqrt(maxf(ls2 / n - lm * lm, 0.0)) / (gstd + 1e-4)
	f.gray = gray
	return f


static func _percentile(hist: PackedInt32Array, n: int, q: float) -> float:
	var target := q * (n - 1)
	var acc := 0
	for i: int in hist.size():
		acc += hist[i]
		if acc > target:
			return i / 765.0
	return 1.0


static func _is_normal(f: Dictionary) -> bool:
	return (f.mean_b > 0.7 and absf(f.mean_r - 0.5) < 0.15 and absf(f.mean_g - 0.5) < 0.15
			and f.nlen_mean > 0.85 and f.nlen_mean < 1.15 and f.nlen_std < 0.15)


## Channels stuck at 0 or 1 - typical for packed masks (HDRP mask: R metal = 0, B detail = 0).
static func _pinned(f: Dictionary) -> Array:
	var means := [f.mean_r, f.mean_g, f.mean_b]
	var out := []
	for c: int in 3:
		if f.ch_std[c] < 0.003 and (means[c] < 0.02 or means[c] > 0.98):
			out.append(c)
	return out


static func _single_class(f: Dictionary) -> String:
	if _is_normal(f):
		return "normal"
	if f.chroma > 0.003:
		return "packed" if _pinned(f).size() >= 1 and f.chroma > 0.25 else "color"
	return "gray"


static func _corr(a: PackedFloat32Array, b: PackedFloat32Array) -> float:
	var n := a.size()
	var ma := 0.0; var mb := 0.0
	for i: int in n:
		ma += a[i]; mb += b[i]
	ma /= n; mb /= n
	var sab := 0.0; var saa := 0.0; var sbb := 0.0
	for i: int in n:
		var u := a[i] - ma
		var v := b[i] - mb
		sab += u * v; saa += u * u; sbb += v * v
	return sab / (sqrt(saa * sbb) + 1e-9)


## Correlation of a grey map's slopes with the normal map's X and Y.
static func _grad_corr(gray: PackedFloat32Array, nrm: Image) -> Vector2:
	var d := nrm.get_data()
	var n := SIZE * SIZE
	var dx := PackedFloat32Array(); dx.resize(n)
	var dy := PackedFloat32Array(); dy.resize(n)
	var nx := PackedFloat32Array(); nx.resize(n)
	var ny := PackedFloat32Array(); ny.resize(n)
	for y: int in SIZE:
		var yu := ((y + SIZE - 1) % SIZE) * SIZE
		var yd := ((y + 1) % SIZE) * SIZE
		var row := y * SIZE
		for x: int in SIZE:
			var i := row + x
			dx[i] = (gray[row + (x + 1) % SIZE] - gray[row + (x + SIZE - 1) % SIZE]) * 0.5
			dy[i] = (gray[yd + x] - gray[yu + x]) * 0.5
			nx[i] = d[i * 4] / 127.5 - 1.0
			ny[i] = d[i * 4 + 1] / 127.5 - 1.0
	return Vector2(_corr(dx, nx), _corr(dy, ny))


## paths: image files that belong to one material.
## Returns {"kinds": {path: kind}, "conf": {path: "high"|"medium"|"low"}, "convention": "OpenGL"|"DirectX"|""}.
## kind is one of color, normal, height, ao, roughness, packed, metallic, flat.
static func classify_set(paths: Array) -> Dictionary:
	var key := ""
	for p in paths:
		key += "%s@%d;" % [p, FileAccess.get_modified_time(p)]
	if _cache.has(key):
		return _cache[key]

	var imgs := {}
	var feats := {}
	for p in paths:
		var im := _load_small(p)
		if im != null:
			imgs[p] = im
			feats[p] = _features(im)
	var kinds := {}
	var conf := {}
	var convention := ""
	var nrm: Image = null
	var grays: Array = []
	for p in feats:
		var k := _single_class(feats[p])
		if k == "gray":
			grays.append(p)
		else:
			kinds[p] = k
			conf[p] = "high"
			if k == "normal" and nrm == null:
				nrm = imgs[p]
	for p in grays:
		var f: Dictionary = feats[p]
		f.hscore = 0.0; f.cx = 0.0; f.cy = 0.0
		if nrm != null and f.gstd > 0.005:
			var c := _grad_corr(f.gray, nrm)
			f.cx = c.x; f.cy = c.y
			f.hscore = (absf(c.x) + absf(c.y)) * 0.5
	var left: Array = grays.duplicate()

	# 0) flat maps carry nothing: the packer uses defaults instead
	for p in left.duplicate():
		var f: Dictionary = feats[p]
		if f.p95 - f.p05 < 0.02 and f.gstd < 0.006:
			kinds[p] = "flat"; conf[p] = "high"; left.erase(p)
	# 1) metallic: almost only pure black / white
	for p in left.duplicate():
		var f: Dictionary = feats[p]
		if f.binary > 0.8 and not (f.p50 > 0.9 and f.p05 > 0.5 and f.gstd > 0.004):
			kinds[p] = "metallic"; conf[p] = "medium"; left.erase(p)
	# 2) height: its slopes match the normal map; smooth mid tones help
	var height := ""
	if not left.is_empty():
		var best: String = left[0]
		for p in left:
			if _hs(feats[p]) > _hs(feats[best]):
				best = p
		if _hs(feats[best]) >= 1.8:
			var f: Dictionary = feats[best]
			if f.hscore > 0.3:
				convention = "OpenGL" if (f.cx < 0) == (f.cy < 0) else "DirectX"
			kinds[best] = "height"
			conf[best] = "high" if f.hscore > 0.7 else "medium"
			left.erase(best)
			height = best
	# 3) AO: bright with a dark tail, follows the relief
	if not left.is_empty():
		var best_ao := ""
		var best_s := -1.0
		for p in left:
			var f: Dictionary = feats[p]
			var s := 0.0
			if f.p50 > 0.6: s += 1.0
			if f.skew < -0.2: s += 0.6
			if height != "" and _corr(f.gray, feats[height].gray) > 0.2: s += 0.6
			if s > best_s:
				best_s = s; best_ao = p
		if best_s >= 1.0:
			kinds[best_ao] = "ao"; conf[best_ao] = "medium"; left.erase(best_ao)
	# 4) the rest is roughness, the most varied first
	left.sort_custom(func(a, b): return feats[a].gstd > feats[b].gstd)
	for p in left:
		kinds[p] = "roughness"; conf[p] = "low"
	# 5) no colour at all: the most varied grey map is probably a grey albedo
	if not kinds.values().has("color"):
		var cand := ""
		for p in kinds:
			if kinds[p] in ["roughness", "ao"] and feats[p].gstd > 0.01:
				if cand == "" or feats[p].gstd > feats[cand].gstd:
					cand = p
		if cand != "":
			kinds[cand] = "color"; conf[cand] = "low"
	# which channels of a packed map are pinned decides mask (HDRP) vs ORM
	var packed_layout := {}
	for p in kinds:
		if kinds[p] == "packed":
			packed_layout[p] = "mask" if _pinned(feats[p]).has(0) else "orm"

	var res := {"kinds": kinds, "conf": conf, "convention": convention, "packed": packed_layout}
	_cache[key] = res
	return res


static func _hs(f: Dictionary) -> float:
	var s: float = 2.0 * f.hscore
	if f.p50 > 0.3 and f.p50 < 0.65: s += 0.4
	if f.detail < 0.8: s += 0.4
	if f.detail < 0.45 and f.gstd > 0.08 and f.p50 > 0.12 and f.p50 < 0.65:
		s += 1.0
	return s


## Turns a classification into packer map kinds: {kind: path}, several colours -> several entries.
## Returns Array of map dictionaries (one per colour map).
static func to_maps(res: Dictionary) -> Array:
	var base := {}
	var colors: Array = []
	for p in res.kinds:
		match res.kinds[p]:
			"color":
				colors.append(p)
			"normal":
				base["normal_dx" if res.convention == "DirectX" else "normal"] = p
			"height", "ao", "roughness":
				if not base.has(res.kinds[p]):
					base[res.kinds[p]] = p
			"packed":
				base[res.packed[p]] = p
	colors.sort()
	var out: Array = []
	for c in colors:
		var m := base.duplicate()
		m["color"] = c
		out.append(m)
	return out
