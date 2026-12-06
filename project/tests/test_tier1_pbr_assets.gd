extends RefCounted

const MANIFEST_PATH := "res://data/assets-manifest.json"
const REPORT_PATH := "res://data/tier1-build-report.json"
const MAX_TOTAL_PACK_BYTES := 10485760  # 10.0 MiB

const REQUIRED_TIER1_IDS := [
	"bioprinting_bench",
	"regen_incubator_bench",
	"artificial_womb_bench",
	"diaper_machine_m01_gantry",
	"lab_workbench",
	"drone_printer_r2",
	"hydro_rack_4tier",
	"battery_cabinet_20kwh",
	"solar_panel_row_5kw",
	"water_cistern_200l",
	"kitchen_galley",
	"robot_charger_pad",
	"air_scrubber_unit",
	"surface_shed_module",
	"storage_shelf",
	"partition_wall_4m",
	"grow_led_bar",
	"weightlifting_rack",
	"animal_pen_shelter",
	"drone_part_tag_enclosure",
	"researcher_avatar",
	"robot_atlas_01",
	"robot_pocketpal_02",
	"animal_rover_01",
	"animal_clover_02",
	"offworld_fission_pod",
	"offworld_airlock_collar",
	"surface_hatch_house",
	"florida_pine_tree",
]

const VALID_SOURCE_PROVENANCE := [
	"sibling_cad_import",
	"blender_bpy_pbr",
	"ai_ingested",
]


func run(t: TestHarness) -> void:
	var forbidden_ws := "/" + "workspace/"
	var forbidden_home := "/" + "home/" + "vscode/"
	var forbidden_users := "/" + "Users/"

	var manifest_text := FileAccess.get_file_as_string(MANIFEST_PATH)
	t.assert_true(not manifest_text.is_empty(), "assets-manifest.json must exist")
	if manifest_text.is_empty():
		return

	t.assert_true(
		not manifest_text.contains(forbidden_ws) and not manifest_text.contains(forbidden_home) and not manifest_text.contains(forbidden_users),
		"zero host path leaks in assets-manifest.json"
	)

	var parsed_manifest: Variant = JSON.parse_string(manifest_text)
	t.assert_true(parsed_manifest is Dictionary, "assets-manifest.json must parse as Dictionary")
	if not (parsed_manifest is Dictionary):
		return
	var manifest: Dictionary = parsed_manifest
	var assets: Dictionary = manifest.get("assets", {})

	var populated_ids: Array[String] = []
	var total_glb_bytes := 0

	for req_id in REQUIRED_TIER1_IDS:
		t.assert_true(assets.has(req_id), "assets-manifest must include Tier-1 asset: " + req_id)

	for asset_id_var in assets.keys():
		var asset_id := str(asset_id_var)
		var entry: Dictionary = assets[asset_id_var]
		var glb_val: Variant = entry.get("tier1_glb", null)
		if glb_val == null:
			continue

		populated_ids.append(asset_id)
		t.assert_true(glb_val is String, "tier1_glb must be String on " + asset_id)
		var glb_path := str(glb_val)
		t.assert_true(glb_path.begins_with("res://assets/tier1/") and glb_path.ends_with(".glb"), "valid tier1_glb path on " + asset_id)
		t.assert_true(FileAccess.file_exists(glb_path), "tier1_glb file exists on disk: " + glb_path)

		# SHA-256 & byte-length verification against actual file on disk
		var expected_sha := str(entry.get("tier1_sha256", ""))
		t.assert_true(_is_hex_sha256(expected_sha), "tier1_sha256 must be 64 hex chars on " + asset_id)
		var expected_bytes := int(entry.get("tier1_bytes", 0))
		t.assert_gt(float(expected_bytes), 0.0, "tier1_bytes > 0 on " + asset_id)

		if FileAccess.file_exists(glb_path):
			var raw_bytes := FileAccess.get_file_as_bytes(glb_path)
			t.assert_eq(raw_bytes.size(), expected_bytes, "tier1_bytes matches file size on " + asset_id)
			total_glb_bytes += raw_bytes.size()
			var actual_sha := _sha256_bytes(raw_bytes)
			t.assert_eq(actual_sha, expected_sha, "tier1_sha256 matches file digest on " + asset_id)

		# LOD distance & triangle metadata checks
		var lod_dists: Variant = entry.get("lod_distances_m", null)
		t.assert_true(lod_dists is Array and (lod_dists as Array).size() == 3, "lod_distances_m has 3 floats on " + asset_id)
		if lod_dists is Array and (lod_dists as Array).size() == 3:
			var d0 := float((lod_dists as Array)[0])
			var d1 := float((lod_dists as Array)[1])
			var d2 := float((lod_dists as Array)[2])
			t.assert_near(d0, 0.0, 1e-4, "lod_distances_m[0] == 0.0 on " + asset_id)
			t.assert_gt(d1, d0, "lod_distances_m[1] > lod_distances_m[0] on " + asset_id)
			t.assert_gt(d2, d1, "lod_distances_m[2] > lod_distances_m[1] on " + asset_id)

		var lod_tris: Variant = entry.get("lod_tris", null)
		t.assert_true(lod_tris is Dictionary, "lod_tris dict present on " + asset_id)
		if lod_tris is Dictionary:
			var lt: Dictionary = lod_tris
			var t0 := int(lt.get("lod0", 0))
			var t1 := int(lt.get("lod1", 0))
			var t2 := int(lt.get("lod2", 0))
			t.assert_gt(float(t2), 0.0, "lod_tris.lod2 > 0 on " + asset_id)
			t.assert_true(t0 > t1 and t1 > t2, "lod0 > lod1 > lod2 on " + asset_id)

		var src_prov := str(entry.get("source_provenance", ""))
		t.assert_true(src_prov in VALID_SOURCE_PROVENANCE, "valid source_provenance on " + asset_id)

		# Load via ResourceLoader as PackedScene & inspect 3-tier LODs, COLOR_0 AO, and metric AABB
		if FileAccess.file_exists(glb_path):
			var res := ResourceLoader.load(glb_path)
			t.assert_true(res is PackedScene, "ResourceLoader loads PackedScene for " + asset_id)
			if res is PackedScene:
				var inst := (res as PackedScene).instantiate()
				t.assert_true(inst is Node3D, "instantiated GLB root is Node3D for " + asset_id)
				if inst is Node3D:
					var root_3d := inst as Node3D
					var lod0 := _find_mesh_instance(root_3d, "LOD0_High")
					var lod1 := _find_mesh_instance(root_3d, "LOD1_Medium")
					var lod2 := _find_mesh_instance(root_3d, "LOD2_Low")
					t.assert_true(lod0 != null, "LOD0_High MeshInstance3D present in " + asset_id)
					t.assert_true(lod1 != null, "LOD1_Medium MeshInstance3D present in " + asset_id)
					t.assert_true(lod2 != null, "LOD2_Low MeshInstance3D present in " + asset_id)

					var mesh_tris: Array[int] = []
					for lod_pair in [["LOD0_High", lod0], ["LOD1_Medium", lod1], ["LOD2_Low", lod2]]:
						var lod_label := str(lod_pair[0])
						var mi := lod_pair[1] as MeshInstance3D
						if mi == null or mi.mesh == null:
							mesh_tris.append(0)
							continue
						var sc := mi.mesh.get_surface_count()
						t.assert_true(sc >= 1, "%s has >= 1 surface in %s" % [lod_label, asset_id])
						var tri_count := 0
						var all_surfaces_have_vertex_color := sc >= 1
						for s_idx in range(sc):
							var arrays := mi.mesh.surface_get_arrays(s_idx)
							var surface_has_color := false
							if arrays.size() > Mesh.ARRAY_COLOR and arrays[Mesh.ARRAY_COLOR] != null:
								var cols: PackedColorArray = arrays[Mesh.ARRAY_COLOR]
								if cols.size() > 0:
									surface_has_color = true
							if not surface_has_color:
								all_surfaces_have_vertex_color = false
							var idx_arr: Variant = arrays[Mesh.ARRAY_INDEX] if arrays.size() > Mesh.ARRAY_INDEX else null
							if idx_arr is PackedInt32Array and (idx_arr as PackedInt32Array).size() > 0:
								tri_count += (idx_arr as PackedInt32Array).size() / 3
							elif arrays.size() > Mesh.ARRAY_VERTEX and arrays[Mesh.ARRAY_VERTEX] is PackedVector3Array:
								tri_count += (arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array).size() / 3
						t.assert_true(
							all_surfaces_have_vertex_color,
							"%s has baked COLOR_0 vertex AO on all %d surface(s) in %s" % [lod_label, sc, asset_id]
						)
						t.assert_true(tri_count > 0, "%s has > 0 triangles in %s" % [lod_label, asset_id])
						mesh_tris.append(tri_count)

						if asset_id == "hydro_rack_4tier":
							var has_foliage_slot := false
							var has_grow_led_slot := false
							for s_idx in range(sc):
								var smat := mi.mesh.surface_get_material(s_idx)
								if smat == null:
									continue
								var smname := str(smat.resource_name).strip_edges()
								if smname == "PBR_foliage_green":
									has_foliage_slot = true
								elif smname == "PBR_led_grow_emissive":
									has_grow_led_slot = true
							t.assert_true(
								has_foliage_slot,
								"%s on hydro_rack_4tier preserves PBR_foliage_green material slot" % lod_label
							)
							t.assert_true(
								has_grow_led_slot,
								"%s on hydro_rack_4tier preserves PBR_led_grow_emissive material slot" % lod_label
							)

					if mesh_tris.size() == 3:
						t.assert_true(
							mesh_tris[0] > mesh_tris[1] and mesh_tris[1] > mesh_tris[2] and mesh_tris[2] > 0,
							"imported Godot mesh tris strictly monotonic (lod0=%d > lod1=%d > lod2=%d > 0) on %s" % [
								mesh_tris[0], mesh_tris[1], mesh_tris[2], asset_id
							]
						)
						if lod_tris is Dictionary:
							var lt_check: Dictionary = lod_tris
							t.assert_eq(
								mesh_tris[0],
								int(lt_check.get("lod0", -1)),
								"LOD0_High imported tris match manifest lod_tris.lod0 on " + asset_id
							)
							t.assert_eq(
								mesh_tris[1],
								int(lt_check.get("lod1", -1)),
								"LOD1_Medium imported tris match manifest lod_tris.lod1 on " + asset_id
							)
							t.assert_eq(
								mesh_tris[2],
								int(lt_check.get("lod2", -1)),
								"LOD2_Low imported tris match manifest lod_tris.lod2 on " + asset_id
							)

					if lod0 != null and lod0.mesh != null:
						var aabb := _transformed_aabb(root_3d, lod0)
						t.assert_true(
							is_finite(aabb.position.x) and is_finite(aabb.position.y) and is_finite(aabb.position.z)
							and is_finite(aabb.size.x) and is_finite(aabb.size.y) and is_finite(aabb.size.z),
							"LOD0_High finite AABB on " + asset_id
						)
						t.assert_near(aabb.position.y, 0.0, 0.035, "LOD0_High bottom flush at y=0 on " + asset_id)
						var center := aabb.position + aabb.size * 0.5
						t.assert_near(center.x, 0.0, 0.06, "LOD0_High centered on X on " + asset_id)
						t.assert_near(center.z, 0.0, 0.06, "LOD0_High centered on Z on " + asset_id)

						# Verify LOD1_Medium and LOD2_Low preserve LOD0_High bounding envelope (0.80x..1.15x per axis, grounded within +/-0.08 m)
						for sub_pair in [["LOD1_Medium", lod1], ["LOD2_Low", lod2]]:
							var sub_lbl := str(sub_pair[0])
							var sub_mi := sub_pair[1] as MeshInstance3D
							if sub_mi != null and sub_mi.mesh != null:
								var sub_aabb := _transformed_aabb(root_3d, sub_mi)
								t.assert_near(
									sub_aabb.position.y,
									0.0,
									0.08,
									"%s grounded within +/-0.08 m on %s" % [sub_lbl, asset_id]
								)
								for ax_pair in [
									["x", aabb.size.x, sub_aabb.size.x],
									["y", aabb.size.y, sub_aabb.size.y],
									["z", aabb.size.z, sub_aabb.size.z],
								]:
									var ax_name := str(ax_pair[0])
									var d0 := float(ax_pair[1])
									var dk := float(ax_pair[2])
									if d0 > 0.01:
										var r_ax := dk / d0
										t.assert_true(
											r_ax >= 0.80 and r_ax <= 1.15,
											"%s AABB.%s ratio %.3f (%.3f vs LOD0 %.3f) within [0.80, 1.15] on %s" % [
												sub_lbl, ax_name, r_ax, dk, d0, asset_id
											]
										)

						var tier0: Dictionary = entry.get("tier0_procedural", {})
						var sz_arr: Array = tier0.get("size_m", [])
						if sz_arr.size() == 3:
							var target := Vector3(float(sz_arr[0]), float(sz_arr[1]), float(sz_arr[2]))
							if src_prov == "ai_ingested":
								# AI-ingested assets scale uniformly to target height with a 2.15x footprint safety clamp (allows splayed A-pose arms).
								var max_fp_x := target.x * 2.20 + 0.03
								var max_fp_z := target.z * 2.20 + 0.03
								t.assert_gt(aabb.size.x, 0.02, "AI-ingested LOD0_High AABB size.x > 0.02 on " + asset_id)
								t.assert_gt(aabb.size.z, 0.02, "AI-ingested LOD0_High AABB size.z > 0.02 on " + asset_id)
								t.assert_true(
									aabb.size.x <= max_fp_x,
									"AI-ingested LOD0_High AABB size.x (%.3f) <= 2.20x target (%.3f) on %s" % [aabb.size.x, max_fp_x, asset_id]
								)
								t.assert_true(
									aabb.size.z <= max_fp_z,
									"AI-ingested LOD0_High AABB size.z (%.3f) <= 2.20x target (%.3f) on %s" % [aabb.size.z, max_fp_z, asset_id]
								)
								var footprint_clamped := (aabb.size.x >= target.x * 2.10) or (aabb.size.z >= target.z * 2.10)
								if footprint_clamped:
									t.assert_true(
										aabb.size.y <= target.y + 0.05 and aabb.size.y >= target.y * 0.35,
										"AI-ingested footprint-clamped LOD0_High height (%.3f) within [0.35x, 1.0x+0.05] of target %.3f on %s" % [aabb.size.y, target.y, asset_id]
									)
								else:
									var tol_y_ai := maxf(0.05, target.y * 0.16)
									t.assert_near(aabb.size.y, target.y, tol_y_ai, "AI-ingested LOD0_High AABB size.y matches size_m on " + asset_id)
							else:
								var tol_x := maxf(0.03, target.x * 0.16)
								var tol_y := maxf(0.03, target.y * 0.16)
								var tol_z := maxf(0.03, target.z * 0.16)
								t.assert_near(aabb.size.x, target.x, tol_x, "LOD0_High AABB size.x matches size_m on " + asset_id)
								t.assert_near(aabb.size.y, target.y, tol_y, "LOD0_High AABB size.y matches size_m on " + asset_id)
								t.assert_near(aabb.size.z, target.z, tol_z, "LOD0_High AABB size.z matches size_m on " + asset_id)
				if inst != null:
					inst.free()

	t.assert_true(populated_ids.size() >= 29, "assets-manifest must have >= 29 populated tier1_glb entries (got %d)" % populated_ids.size())
	for req_id in REQUIRED_TIER1_IDS:
		t.assert_contains(populated_ids, req_id, "required Tier-1 asset populated: " + req_id)

	t.assert_true(
		total_glb_bytes > 0 and total_glb_bytes <= MAX_TOTAL_PACK_BYTES,
		"total Tier-1 GLB pack size (%d bytes) must be in (0, %d] (<= 10.0 MiB)" % [total_glb_bytes, MAX_TOTAL_PACK_BYTES]
	)

	# Build report & path hygiene checks
	var report_text := FileAccess.get_file_as_string(REPORT_PATH)
	t.assert_true(not report_text.is_empty(), "tier1-build-report.json must exist")
	if not report_text.is_empty():
		t.assert_true(
			not report_text.contains(forbidden_ws) and not report_text.contains(forbidden_home) and not report_text.contains(forbidden_users),
			"zero host path leaks in tier1-build-report.json"
		)
		var parsed_report: Variant = JSON.parse_string(report_text)
		t.assert_true(parsed_report is Dictionary, "tier1-build-report.json parses as Dictionary")
		if parsed_report is Dictionary:
			var rep_assets: Variant = (parsed_report as Dictionary).get("assets", null)
			t.assert_true(rep_assets is Dictionary and (rep_assets as Dictionary).size() >= 29, "tier1-build-report covers >= 29 assets")

	var repo_root := ProjectSettings.globalize_path("res://..").simplify_path()
	for rel_file in [
		"docs/superpowers/plans/2026-12-03-milestone-3-pbr-assets-and-mujoco.md",
		"assets_pipeline/build_assets.py",
		"assets_pipeline/README.md",
		"tools/build_tier1_assets.sh",
	]:
		var abs_path := repo_root.path_join(rel_file)
		var content := FileAccess.get_file_as_string(abs_path)
		t.assert_true(not content.is_empty(), "file must exist and be non-empty: " + rel_file)
		t.assert_true(
			not content.contains(forbidden_ws) and not content.contains(forbidden_home) and not content.contains(forbidden_users),
			"zero host path leaks in " + rel_file
		)


func _find_mesh_instance(node: Node, target_name: String) -> MeshInstance3D:
	if node is MeshInstance3D and node.name == target_name:
		return node as MeshInstance3D
	for ch in node.get_children():
		var found := _find_mesh_instance(ch, target_name)
		if found != null:
			return found
	return null


func _transformed_aabb(root_3d: Node3D, mi: MeshInstance3D) -> AABB:
	var xf := Transform3D.IDENTITY
	var cur: Node = mi
	while cur != null and cur != root_3d:
		if cur is Node3D:
			xf = (cur as Node3D).transform * xf
		cur = cur.get_parent()
	var local_aabb := mi.mesh.get_aabb()
	var corners: Array[Vector3] = []
	for ix in [0.0, 1.0]:
		for iy in [0.0, 1.0]:
			for iz in [0.0, 1.0]:
				var c := local_aabb.position + Vector3(local_aabb.size.x * ix, local_aabb.size.y * iy, local_aabb.size.z * iz)
				corners.append(xf * c)
	var min_p := corners[0]
	var max_p := corners[0]
	for p in corners:
		min_p = min_p.min(p)
		max_p = max_p.max(p)
	return AABB(min_p, max_p - min_p)


func _is_hex_sha256(s: String) -> bool:
	if s.length() != 64:
		return false
	for i in range(64):
		var c := s.unicode_at(i)
		var is_digit := c >= 48 and c <= 57
		var is_hex_lower := c >= 97 and c <= 102
		if not (is_digit or is_hex_lower):
			return false
	return true


func _sha256_bytes(data: PackedByteArray) -> String:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(data)
	return ctx.finish().hex_encode()
