// Test for the generated bindings. Drives nearly the whole meshoptimizer
// API so every foreign symbol is link-tested on each target, and on wasm every
// libc dependency (allocator, math) is forced to resolve. Round-trips are
// checked where cheap. Runs natively and, via WASI, on wasm.
package test

import "base:runtime"
import "core:c"
import "core:fmt"
import "core:slice"

import meshopt "../meshopt"

GRID :: 6 // 36 vertices, 50 triangles, 150 indices

Vertex :: struct {
	pos:    [3]f32,
	normal: [3]f32,
	uv:     [2]f32,
	color:  [4]f32,
}

g_checks := 0
g_ctx: runtime.Context

check :: proc(cond: bool, msg: string, loc := #caller_location) {
	g_checks += 1
	fmt.assertf(cond, msg, loc = loc)
}

finite :: proc(x: f32) -> bool {
	return x == x && x < 1e30 && x > -1e30
}

positions :: proc(v: []Vertex) -> ^f32 {
	return cast(^f32)raw_data(v) // pos is the first field
}

// meshopt calls the allocator only for temporary working sets; wire it to Odin's
// heap allocator so this exercises the setAllocator callback binding too.
meshopt_alloc :: proc "c" (size: c.size_t) -> rawptr {
	context = g_ctx
	data, err := runtime.mem_alloc(int(size))
	return err == nil ? raw_data(data) : nil
}

meshopt_free :: proc "c" (p: rawptr) {
	context = g_ctx
	if p != nil {
		runtime.mem_free(p)
	}
}

main :: proc() {
	g_ctx = context
	meshopt.setAllocator(meshopt_alloc, meshopt_free)

	verts, indices := build_grid()
	defer delete(verts)
	defer delete(indices)

	scalars()
	remapping(verts, indices)
	derived_index_buffers(verts, indices)
	optimizers(verts, indices)
	analyzers(verts, indices)
	index_codec(verts, indices)
	vertex_codec(verts)
	filters()
	simplification(verts, indices)
	stripping(verts, indices)
	meshlets(verts, indices)
	bounds(verts, indices)
	spatial(verts, indices)
	tangents(verts, indices)
	opacity(verts, indices)

	fmt.printfln("all %d checks passed", g_checks)
}

build_grid :: proc() -> (verts: []Vertex, indices: []u32) {
	verts = make([]Vertex, GRID * GRID)
	d := f32(GRID - 1)
	for y in 0 ..< GRID {
		for x in 0 ..< GRID {
			verts[y * GRID + x] = Vertex {
				pos    = {f32(x), f32(y), 0},
				normal = {0, 0, 1},
				uv     = {f32(x) / d, f32(y) / d},
				color  = {f32(x) / d, f32(y) / d, 0.5, 1.0},
			}
		}
	}

	tris := make([dynamic]u32)
	for y in 0 ..< GRID - 1 {
		for x in 0 ..< GRID - 1 {
			a := u32(y * GRID + x)
			b := a + 1
			cc := a + GRID
			d := cc + 1
			append(&tris, a, cc, b, b, cc, d)
		}
	}
	indices = tris[:]
	return
}

scalars :: proc() {
	h := meshopt.quantizeHalf(1.0)
	check(meshopt.dequantizeHalf(h) == 1.0, "half round-trip of 1.0 must be exact")
	check(meshopt.quantizeFloat(1.25, 10) == 1.25, "quantizeFloat must preserve exact values")

	minv := [3]f32{-1, -1, -1}
	maxv := [3]f32{1, 1, 1}
	exp := meshopt.computePositionExponent(&minv[0], &maxv[0], -10, 16)
	check(exp >= -10, "position exponent must respect min_exp")
}

remapping :: proc(verts: []Vertex, indices: []u32) {
	remap := make([]u32, len(verts))
	defer delete(remap)

	unique := meshopt.generateVertexRemap(
		&remap[0], &indices[0], len(indices),
		raw_data(verts), len(verts), size_of(Vertex),
	)
	check(unique <= len(verts) && unique > 0, "vertex remap must not invent vertices")

	stream := meshopt.Stream {
		data   = &verts[0].pos.x,
		size   = size_of([3]f32),
		stride = size_of(Vertex),
	}
	multi := meshopt.generateVertexRemapMulti(
		&remap[0], &indices[0], len(indices), len(verts), &stream, 1,
	)
	check(multi <= len(verts), "multi-stream remap must not invent vertices")

	custom := meshopt.generateVertexRemapCustom(
		&remap[0], &indices[0], len(indices),
		positions(verts), len(verts), size_of(Vertex), remap_eq, nil,
	)
	check(custom <= len(verts), "custom remap must not invent vertices")

	// Apply the remap so remapVertexBuffer/remapIndexBuffer are exercised.
	rverts := make([]Vertex, unique)
	defer delete(rverts)
	rindices := make([]u32, len(indices))
	defer delete(rindices)
	meshopt.remapVertexBuffer(raw_data(rverts), raw_data(verts), len(verts), size_of(Vertex), &remap[0])
	meshopt.remapIndexBuffer(&rindices[0], &indices[0], len(indices), &remap[0])

	fetch := meshopt.optimizeVertexFetchRemap(&remap[0], &indices[0], len(indices), len(verts))
	check(fetch <= len(verts), "fetch remap must not invent vertices")

	meshopt.spatialSortRemap(&remap[0], positions(verts), len(verts), size_of(Vertex))
}

remap_eq :: proc "c" (ctx: rawptr, a: u32, b: u32) -> i32 {
	return 0
}

derived_index_buffers :: proc(verts: []Vertex, indices: []u32) {
	shadow := make([]u32, len(indices))
	defer delete(shadow)
	meshopt.generateShadowIndexBuffer(
		&shadow[0], &indices[0], len(indices),
		raw_data(verts), len(verts), size_of([3]f32), size_of(Vertex),
	)

	stream := meshopt.Stream{data = &verts[0].pos.x, size = size_of([3]f32), stride = size_of(Vertex)}
	meshopt.generateShadowIndexBufferMulti(&shadow[0], &indices[0], len(indices), len(verts), &stream, 1)

	posremap := make([]u32, len(verts))
	defer delete(posremap)
	meshopt.generatePositionRemap(&posremap[0], positions(verts), len(verts), size_of(Vertex))

	adjacency := make([]u32, len(indices) * 2)
	defer delete(adjacency)
	meshopt.generateAdjacencyIndexBuffer(
		&adjacency[0], &indices[0], len(indices), positions(verts), len(verts), size_of(Vertex),
	)

	tess := make([]u32, len(indices) * 4)
	defer delete(tess)
	meshopt.generateTessellationIndexBuffer(
		&tess[0], &indices[0], len(indices), positions(verts), len(verts), size_of(Vertex),
	)

	provoking := make([]u32, len(indices))
	defer delete(provoking)
	reorder := make([]u32, len(verts) + len(indices) / 3)
	defer delete(reorder)
	rc := meshopt.generateProvokingIndexBuffer(
		&provoking[0], &reorder[0], &indices[0], len(indices), len(verts),
	)
	check(rc >= len(verts), "provoking reorder table must cover every vertex")

	filtered := make([]u32, len(indices))
	defer delete(filtered)
	fc := meshopt.filterIndexBuffer(
		&filtered[0], &indices[0], len(indices),
		raw_data(verts), len(verts), size_of([3]f32), size_of(Vertex),
	)
	check(fc <= len(indices) && fc % 3 == 0, "filterIndexBuffer must return whole triangles")

	fcm := meshopt.filterIndexBufferMulti(&filtered[0], &indices[0], len(indices), len(verts), &stream, 1)
	check(fcm <= len(indices) && fcm % 3 == 0, "filterIndexBufferMulti must return whole triangles")
}

optimizers :: proc(verts: []Vertex, indices: []u32) {
	optimized := make([]u32, len(indices))
	defer delete(optimized)
	meshopt.optimizeVertexCache(&optimized[0], &indices[0], len(indices), len(verts))

	scratch := make([]u32, len(indices))
	defer delete(scratch)
	meshopt.optimizeVertexCacheStrip(&scratch[0], &indices[0], len(indices), len(verts))
	meshopt.optimizeVertexCacheFifo(&scratch[0], &indices[0], len(indices), len(verts), 16)

	// optimizeOverdraw wants vertex-cache-optimized input.
	meshopt.optimizeOverdraw(
		&scratch[0], &optimized[0], len(indices), positions(verts), len(verts), size_of(Vertex), 1.05,
	)

	idx := slice.clone(indices)
	defer delete(idx)
	vdst := make([]Vertex, len(verts))
	defer delete(vdst)
	uv := meshopt.optimizeVertexFetch(
		raw_data(vdst), &idx[0], len(idx), raw_data(verts), len(verts), size_of(Vertex),
	)
	check(uv <= len(verts) && uv > 0, "vertex fetch must not invent vertices")
}

analyzers :: proc(verts: []Vertex, indices: []u32) {
	vc := meshopt.analyzeVertexCache(&indices[0], len(indices), len(verts), 16, 0, 0)
	check(vc.atvr >= 1.0 && finite(vc.acmr), "vertex-cache ATVR must be at least 1.0")

	vf := meshopt.analyzeVertexFetch(&indices[0], len(indices), len(verts), size_of(Vertex))
	check(vf.overfetch >= 1.0, "vertex-fetch overfetch must be at least 1.0")

	od := meshopt.analyzeOverdraw(&indices[0], len(indices), positions(verts), len(verts), size_of(Vertex))
	check(od.overdraw >= 1.0, "overdraw must be at least 1.0")

	cov := meshopt.analyzeCoverage(&indices[0], len(indices), positions(verts), len(verts), size_of(Vertex))
	check(finite(cov.extent), "coverage extent must be finite")
}

index_codec :: proc(verts: []Vertex, indices: []u32) {
	meshopt.encodeIndexVersion(1)

	bound := meshopt.encodeIndexBufferBound(len(indices), len(verts))
	buf := make([]u8, bound)
	defer delete(buf)
	enc := meshopt.encodeIndexBuffer(&buf[0], len(buf), &indices[0], len(indices))
	check(enc > 0, "index encode must succeed")
	check(meshopt.decodeIndexVersion(&buf[0], enc) >= 0, "encoded index buffer must report a version")

	decoded := make([]u32, len(indices))
	defer delete(decoded)
	rc := meshopt.decodeIndexBuffer(raw_data(decoded), len(indices), size_of(u32), &buf[0], enc)
	check(rc == 0, "index decode must succeed")
	check(slice.equal(decoded, indices), "index round-trip must be exact")

	sbound := meshopt.encodeIndexSequenceBound(len(indices), len(verts))
	sbuf := make([]u8, sbound)
	defer delete(sbuf)
	senc := meshopt.encodeIndexSequence(&sbuf[0], len(sbuf), &indices[0], len(indices))
	check(senc > 0, "index sequence encode must succeed")
	sdec := make([]u32, len(indices))
	defer delete(sdec)
	src := meshopt.decodeIndexSequence(raw_data(sdec), len(indices), size_of(u32), &sbuf[0], senc)
	check(src == 0 && slice.equal(sdec, indices), "index sequence round-trip must be exact")
}

vertex_codec :: proc(verts: []Vertex) {
	meshopt.encodeVertexVersion(1)

	bound := meshopt.encodeVertexBufferBound(len(verts), size_of(Vertex))
	buf := make([]u8, bound)
	defer delete(buf)
	enc := meshopt.encodeVertexBuffer(&buf[0], len(buf), raw_data(verts), len(verts), size_of(Vertex))
	check(enc > 0, "vertex encode must succeed")
	check(meshopt.decodeVertexVersion(&buf[0], enc) >= 0, "encoded vertex buffer must report a version")

	decoded := make([]Vertex, len(verts))
	defer delete(decoded)
	rc := meshopt.decodeVertexBuffer(raw_data(decoded), len(verts), size_of(Vertex), &buf[0], enc)
	check(rc == 0, "vertex decode must succeed")
	check(slice.equal(slice.to_bytes(decoded), slice.to_bytes(verts)), "vertex round-trip must be exact")

	lbuf := make([]u8, bound)
	defer delete(lbuf)
	lenc := meshopt.encodeVertexBufferLevel(&lbuf[0], len(lbuf), raw_data(verts), len(verts), size_of(Vertex), 3, -1)
	check(lenc > 0, "leveled vertex encode must succeed")
}

filters :: proc() {
	N :: 8

	// Octahedral: unit vectors, 8-bit components, stride 4.
	oct_in := make([]f32, N * 4)
	defer delete(oct_in)
	for i in 0 ..< N {
		oct_in[i * 4 + 0] = 0
		oct_in[i * 4 + 1] = 0
		oct_in[i * 4 + 2] = 1
		oct_in[i * 4 + 3] = 1
	}
	oct := make([]u8, N * 4)
	defer delete(oct)
	meshopt.encodeFilterOct(raw_data(oct), N, 4, 8, &oct_in[0])
	meshopt.decodeFilterOct(raw_data(oct), N, 4)

	// Quaternion: unit quats, 16-bit components, stride 8.
	quat_in := make([]f32, N * 4)
	defer delete(quat_in)
	for i in 0 ..< N {
		quat_in[i * 4 + 3] = 1 // identity quaternion
	}
	quat := make([]u8, N * 8)
	defer delete(quat)
	meshopt.encodeFilterQuat(raw_data(quat), N, 8, 12, &quat_in[0])
	meshopt.decodeFilterQuat(raw_data(quat), N, 8)

	// Color: RGBA, 8-bit components, stride 4.
	col_in := make([]f32, N * 4)
	defer delete(col_in)
	for i in 0 ..< N {
		col_in[i * 4 + 0] = 0.5
		col_in[i * 4 + 1] = 0.25
		col_in[i * 4 + 2] = 0.75
		col_in[i * 4 + 3] = 1.0
	}
	col := make([]u8, N * 4)
	defer delete(col)
	meshopt.encodeFilterColor(raw_data(col), N, 4, 8, &col_in[0])
	meshopt.decodeFilterColor(raw_data(col), N, 4)

	// Exponential: float round-trip. Uses frexpf/ldexpf (wasm_shim.cpp on wasm).
	src := [4]f32{1.0, -2.5, 0.125, 1024.0}
	buf := src
	meshopt.encodeFilterExp(&buf, 1, 16, 15, &src[0], .Separate)
	meshopt.decodeFilterExp(&buf, 1, 16)
	for i in 0 ..< len(src) {
		tol := abs(src[i]) * 1e-3 + 1e-6
		check(abs(buf[i] - src[i]) <= tol, "exponential filter round-trip lost too much precision")
	}
	// Touch the remaining exponent modes so their enum values are exercised.
	for mode in ([]meshopt.Encode_Exp_Mode{.SharedVector, .SharedComponent, .Clamped}) {
		tmp := src
		meshopt.encodeFilterExp(&tmp, 1, 16, 15, &src[0], mode)
	}
}

simplification :: proc(verts: []Vertex, indices: []u32) {
	scale := meshopt.simplifyScale(positions(verts), len(verts), size_of(Vertex))
	check(scale > 0, "simplify scale must be positive")

	target := len(indices) / 2
	dst := make([]u32, len(indices))
	defer delete(dst)

	err: f32
	n := meshopt.simplify(
		&dst[0], &indices[0], len(indices), positions(verts), len(verts), size_of(Vertex),
		target, 1e-2, {}, &err,
	)
	check(n <= len(indices) && n % 3 == 0 && n > 0, "simplify must return whole triangles")

	weights := [3]f32{1, 1, 1}
	na := meshopt.simplifyWithAttributes(
		&dst[0], &indices[0], len(indices), positions(verts), len(verts), size_of(Vertex),
		&verts[0].normal.x, size_of(Vertex), &weights[0], 3, nil, target, 1e-2, {}, &err,
	)
	check(na <= len(indices) && na % 3 == 0, "simplifyWithAttributes must return whole triangles")

	// simplifyWithUpdate destructively rewrites indices/positions/attributes.
	vcopy := slice.clone(verts)
	defer delete(vcopy)
	icopy := slice.clone(indices)
	defer delete(icopy)
	nu := meshopt.simplifyWithUpdate(
		&icopy[0], len(icopy), positions(vcopy), len(vcopy), size_of(Vertex),
		&vcopy[0].normal.x, size_of(Vertex), &weights[0], 3, nil, target, 1e-2, {}, &err,
	)
	check(nu <= len(indices) && nu % 3 == 0, "simplifyWithUpdate must return whole triangles")

	ns := meshopt.simplifySloppy(
		&dst[0], &indices[0], len(indices), positions(verts), len(verts), size_of(Vertex),
		nil, target, 1.0, &err,
	)
	check(ns <= len(indices) && ns % 3 == 0, "simplifySloppy must return whole triangles")

	np := meshopt.simplifyPrune(
		&dst[0], &indices[0], len(indices), positions(verts), len(verts), size_of(Vertex), 1e-2,
	)
	check(np <= len(indices) && np % 3 == 0, "simplifyPrune must return whole triangles")

	pts := make([]u32, len(verts))
	defer delete(pts)
	npt := meshopt.simplifyPoints(
		&pts[0], positions(verts), len(verts), size_of(Vertex),
		&verts[0].color.x, size_of(Vertex), 1.0, len(verts) / 2,
	)
	check(npt <= len(verts) && npt > 0, "simplifyPoints must keep a subset of points")
}

stripping :: proc(verts: []Vertex, indices: []u32) {
	sbound := meshopt.stripifyBound(len(indices))
	strip := make([]u32, sbound)
	defer delete(strip)
	sc := meshopt.stripify(&strip[0], &indices[0], len(indices), len(verts), 0)
	check(sc > 0 && sc <= sbound, "stripify must produce a strip")

	ubound := meshopt.unstripifyBound(sc)
	list := make([]u32, ubound)
	defer delete(list)
	lc := meshopt.unstripify(&list[0], &strip[0], sc, 0)
	check(lc % 3 == 0 && lc > 0, "unstripify must produce whole triangles")
}

meshlets :: proc(verts: []Vertex, indices: []u32) {
	max_verts :: 64
	max_tris :: 64

	bound := meshopt.buildMeshletsBound(len(indices), max_verts, max_tris)
	check(bound > 0, "meshlet bound must be positive")

	ml := make([]meshopt.Meshlet, bound)
	defer delete(ml)
	mv := make([]u32, bound * max_verts)
	defer delete(mv)
	mt := make([]u8, bound * max_tris * 3)
	defer delete(mt)

	count := meshopt.buildMeshlets(
		&ml[0], &mv[0], &mt[0], &indices[0], len(indices),
		positions(verts), len(verts), size_of(Vertex), max_verts, max_tris, 0.0,
	)
	check(count >= 1 && count <= bound, "buildMeshlets must produce at least one meshlet")

	scan := meshopt.buildMeshletsScan(
		&ml[0], &mv[0], &mt[0], &indices[0], len(indices), len(verts), max_verts, max_tris,
	)
	check(scan >= 1, "buildMeshletsScan must produce at least one meshlet")

	fbound := meshopt.buildMeshletsBound(len(indices), max_verts, max_tris / 2)
	fml := make([]meshopt.Meshlet, fbound)
	defer delete(fml)
	fmv := make([]u32, fbound * max_verts)
	defer delete(fmv)
	fmt_ := make([]u8, fbound * max_tris * 3)
	defer delete(fmt_)
	flex := meshopt.buildMeshletsFlex(
		&fml[0], &fmv[0], &fmt_[0], &indices[0], len(indices),
		positions(verts), len(verts), size_of(Vertex), max_verts, max_tris / 2, max_tris, 0.0, 0.0,
	)
	check(flex >= 1, "buildMeshletsFlex must produce at least one meshlet")

	spatial := meshopt.buildMeshletsSpatial(
		&fml[0], &fmv[0], &fmt_[0], &indices[0], len(indices),
		positions(verts), len(verts), size_of(Vertex), max_verts, max_tris / 2, max_tris, 0.5,
	)
	check(spatial >= 1, "buildMeshletsSpatial must produce at least one meshlet")

	// Rebuild deterministically, then optimize/encode the first meshlet.
	count = meshopt.buildMeshlets(
		&ml[0], &mv[0], &mt[0], &indices[0], len(indices),
		positions(verts), len(verts), size_of(Vertex), max_verts, max_tris, 0.0,
	)
	m := ml[0]
	voff := int(m.vertex_offset)
	toff := int(m.triangle_offset)
	vcnt := int(m.vertex_count)
	tcnt := int(m.triangle_count)

	meshopt.optimizeMeshlet(&mv[voff], &mt[toff], tcnt, vcnt)
	meshopt.optimizeMeshletLevel(&mv[voff], vcnt, &mt[toff], tcnt, 3)

	mb := meshopt.computeMeshletBounds(
		&mv[voff], &mt[toff], tcnt, positions(verts), len(verts), size_of(Vertex),
	)
	check(mb.radius >= 0 && finite(mb.radius), "meshlet bounds radius must be non-negative")

	// Encode/decode the meshlet.
	ebound := meshopt.encodeMeshletBound(vcnt, tcnt)
	ebuf := make([]u8, ebound)
	defer delete(ebuf)
	esize := meshopt.encodeMeshlet(&ebuf[0], len(ebuf), &mv[voff], vcnt, &mt[toff], tcnt)
	check(esize > 0, "encodeMeshlet must succeed")

	dv := make([]u32, vcnt)
	defer delete(dv)
	dt := make([]u8, ((tcnt * 3 + 3) / 4) * 4)
	defer delete(dt)
	drc := meshopt.decodeMeshlet(raw_data(dv), vcnt, 4, raw_data(dt), tcnt, 3, &ebuf[0], esize)
	check(drc == 0, "decodeMeshlet must succeed")
	check(slice.equal(dv[:], mv[voff:voff + vcnt]), "meshlet vertex round-trip must be exact")
	// The codec rotates triangle corners, so each decoded triangle is a cyclic
	// rotation of the original (same three vertices, same winding).
	for i in 0 ..< tcnt {
		a, b, cc := mt[toff + i * 3], mt[toff + i * 3 + 1], mt[toff + i * 3 + 2]
		x, y, z := dt[i * 3], dt[i * 3 + 1], dt[i * 3 + 2]
		rotated := (x == a && y == b && z == cc) || (x == b && y == cc && z == a) || (x == cc && y == a && z == b)
		check(rotated, "decoded meshlet triangle must be a rotation of the original")
	}

	// Raw decode wants trailing 16-byte-aligned space; over-allocate.
	rv := make([]u32, vcnt + 8)
	defer delete(rv)
	rt := make([]u32, tcnt + 8)
	defer delete(rt)
	rrc := meshopt.decodeMeshletRaw(&rv[0], vcnt, &rt[0], tcnt, &ebuf[0], esize)
	check(rrc == 0, "decodeMeshletRaw must succeed")

	// extractMeshletIndices on a single cluster (first 32 triangles).
	cluster_tris :: 32
	ci := indices[:cluster_tris * 3]
	ev := make([]u32, 256)
	defer delete(ev)
	et := make([]u8, len(ci))
	defer delete(et)
	eu := meshopt.extractMeshletIndices(&ev[0], &et[0], &ci[0], len(ci))
	check(eu <= 256, "extractMeshletIndices must stay within cluster limits")
	for i in 0 ..< len(ci) {
		check(ev[et[i]] == ci[i], "extracted local indices must reconstruct the cluster")
	}

	// Partition the built meshlets as clusters (grouped by referenced vertices).
	cluster_indices := make([dynamic]u32)
	defer delete(cluster_indices)
	cluster_counts := make([]u32, count)
	defer delete(cluster_counts)
	for i in 0 ..< int(count) {
		c := ml[i]
		for j in 0 ..< int(c.vertex_count) {
			append(&cluster_indices, mv[int(c.vertex_offset) + j])
		}
		cluster_counts[i] = c.vertex_count
	}
	part := make([]u32, count)
	defer delete(part)
	pcount := meshopt.partitionClusters(
		&part[0], &cluster_indices[0], len(cluster_indices), &cluster_counts[0], count,
		positions(verts), len(verts), size_of(Vertex), 2,
	)
	check(pcount >= 1 && pcount <= count, "partitionClusters must produce at least one partition")
}

bounds :: proc(verts: []Vertex, indices: []u32) {
	cluster := indices[:32 * 3] // <=256 unique indices, <=512 triangles
	cb := meshopt.computeClusterBounds(&cluster[0], len(cluster), positions(verts), len(verts), size_of(Vertex))
	check(cb.radius >= 0 && finite(cb.radius), "cluster bounds radius must be non-negative")

	sb := meshopt.computeSphereBounds(positions(verts), len(verts), size_of(Vertex), nil, 0)
	check(sb.radius >= 0 && finite(sb.radius), "sphere bounds radius must be non-negative")
}

spatial :: proc(verts: []Vertex, indices: []u32) {
	tri := make([]u32, len(indices))
	defer delete(tri)
	meshopt.spatialSortTriangles(&tri[0], &indices[0], len(indices), positions(verts), len(verts), size_of(Vertex))

	clustered := make([]u32, len(verts))
	defer delete(clustered)
	meshopt.spatialClusterPoints(&clustered[0], positions(verts), len(verts), size_of(Vertex), 8)
}

tangents :: proc(verts: []Vertex, indices: []u32) {
	tan := make([]f32, len(indices) * 4)
	defer delete(tan)
	meshopt.generateTangents(
		&tan[0], &indices[0], len(indices), positions(verts), len(verts), size_of(Vertex),
		&verts[0].normal.x, size_of(Vertex), &verts[0].uv.x, size_of(Vertex), {},
	)
	for i in 0 ..< len(indices) {
		t := tan[i * 4:i * 4 + 4]
		length := t[0] * t[0] + t[1] * t[1] + t[2] * t[2]
		// Well-formed grid: tangents are unit length with w = +/-1.
		check(abs(length - 1.0) < 1e-2, "tangent xyz must be unit length")
		check(abs(abs(t[3]) - 1.0) < 1e-3, "tangent w must be +/-1")
	}
}

opacity :: proc(verts: []Vertex, indices: []u32) {
	// 2x2 UNORM8 alpha texture, tightly packed (one byte per texel).
	tex := [4]u8{0, 255, 255, 0}
	tw :: 2
	th :: 2

	tri_count := len(indices) / 3
	levels := make([]u8, tri_count)
	defer delete(levels)
	sources := make([]u32, tri_count)
	defer delete(sources)
	omm_indices := make([]i32, tri_count)
	defer delete(omm_indices)

	entries := meshopt.opacityMapMeasure(
		&levels[0], &sources[0], &omm_indices[0], &indices[0], len(indices),
		&verts[0].uv.x, len(verts), size_of(Vertex), tw, th, 2, 0.0,
	)
	check(entries >= 1 && entries <= uint(tri_count), "opacityMapMeasure must produce entries")

	// Rasterize one entry from the first triangle's UVs.
	level :: 1
	states :: 2
	esize := meshopt.opacityMapEntrySize(level, states)
	check(esize > 0, "opacity entry size must be positive")

	data := make([]u8, esize)
	defer delete(data)
	uv0 := verts[indices[0]].uv
	uv1 := verts[indices[1]].uv
	uv2 := verts[indices[2]].uv
	meshopt.opacityMapRasterize(
		&data[0], level, states, &uv0[0], &uv1[0], &uv2[0],
		&tex[0], 1, tw, tw, th,
	)

	// Compact a single-entry map.
	clevels := [1]u8{level}
	coffsets := [1]u32{0}
	cindices := [1]i32{0}
	compacted := meshopt.opacityMapCompact(
		&data[0], len(data), &clevels[0], &coffsets[0], 1, &cindices[0], 1, states,
	)
	// A uniform entry collapses to a special index (-4..-1), so 0 is valid.
	check(compacted <= 1, "opacityMapCompact must not grow the entry count")
}
