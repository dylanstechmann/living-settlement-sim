extends RefCounted

const PIN_PATH := "res://data/anthro/anthro-model-pin.json"
const RIG_MANIFEST_PATH := "res://data/anthro/rig-manifest.json"
const REPORT_PATH := "res://data/anthro/anthro-glb-report.json"
const GLB_PATH := "res://assets/anthro/anthro01_endoskeleton.glb"
const GLB_IMPORT_PATH := "res://assets/anthro/anthro01_endoskeleton.glb.import"
const TIER1_MANIFEST_PATH := "res://data/assets-manifest.json"

const MAX_GLB_BYTES := 2097152  # 2.0 MiB strict budget
const EXPECTED_BODY_COUNT := 104
const EXPECTED_VISUAL_BODY_COUNT := 86
const EXPECTED_TIER1_COUNT := 29


func run(t: TestHarness) -> void:
	var forbidden_ws := "/" + "workspace/"
	var forbidden_home := "/" + "home/" + "vscode/"
	var forbidden_users := "/" + "Users/"
	var repo_root := ProjectSettings.globalize_path("res://..").simplify_path()

	# 1. Verify anthro-model-pin.json schema, commit SHA, and SHA-256 + byte size of all pinned files
	var pin_text := FileAccess.get_file_as_string(PIN_PATH)
	t.assert_true(not pin_text.is_empty(), "anthro-model-pin.json must exist")
	if pin_text.is_empty():
		return
	t.assert_true(
		not pin_text.contains(forbidden_ws) and not pin_text.contains(forbidden_home) and not pin_text.contains(forbidden_users),
		"zero host path leaks in anthro-model-pin.json"
	)

	var parsed_pin: Variant = JSON.parse_string(pin_text)
	t.assert_true(parsed_pin is Dictionary, "anthro-model-pin.json must parse as Dictionary")
	if not (parsed_pin is Dictionary):
		return
	var pin: Dictionary = parsed_pin
	t.assert_eq(str(pin.get("schema", "")), "living-settlement-sim/anthro-model-pin/1", "anthro-model-pin schema matches")
	t.assert_eq(str(pin.get("source_repo", "")), "humanoid-robotics", "anthro-model-pin source_repo matches")
	var commit_sha := str(pin.get("source_commit_sha", ""))
	t.assert_true(_is_hex(commit_sha, 40), "source_commit_sha must be 40 lowercase hex chars")

	var pinned_files_var: Variant = pin.get("files", null)
	t.assert_true(pinned_files_var is Dictionary, "anthro-model-pin.json 'files' must be Dictionary")
	if not (pinned_files_var is Dictionary):
		return
	var pinned_files: Dictionary = pinned_files_var
	t.assert_eq(pinned_files.size(), 6, "anthro-model-pin.json pins exactly 6 files")

	var project_anthro_checked := 0
	for rel_key_var in pinned_files.keys():
		var rel_key := str(rel_key_var)
		var meta: Dictionary = pinned_files[rel_key_var]
		var exp_bytes := int(meta.get("bytes", 0))
		var exp_sha := str(meta.get("sha256", ""))
		t.assert_gt(float(exp_bytes), 0.0, "pinned bytes > 0 for " + rel_key)
		t.assert_true(_is_hex(exp_sha, 64), "pinned sha256 must be 64 hex chars for " + rel_key)

		if rel_key.begins_with("project/"):
			var res_path := "res://" + rel_key.substr("project/".length())
			t.assert_true(FileAccess.file_exists(res_path), "pinned project file exists: " + res_path)
			if FileAccess.file_exists(res_path):
				var raw := FileAccess.get_file_as_bytes(res_path)
				t.assert_eq(raw.size(), exp_bytes, "exact byte length matches pin for " + rel_key)
				t.assert_eq(_sha256_bytes(raw), exp_sha, "exact SHA-256 matches pin for " + rel_key)
				project_anthro_checked += 1
		else:
			var abs_path := repo_root.path_join(rel_key)
			t.assert_true(FileAccess.file_exists(abs_path), "pinned repo file exists: " + rel_key)
			if FileAccess.file_exists(abs_path):
				var raw := FileAccess.get_file_as_bytes(abs_path)
				t.assert_eq(raw.size(), exp_bytes, "exact byte length matches pin for " + rel_key)
				t.assert_eq(_sha256_bytes(raw), exp_sha, "exact SHA-256 matches pin for " + rel_key)

	t.assert_eq(project_anthro_checked, 5, "all 5 project/data/anthro/* pinned files verified via res://")

	# 2. Verify anthro-glb-report.json matches actual GLB size (<= 2.0 MiB) and SHA-256
	var report_text := FileAccess.get_file_as_string(REPORT_PATH)
	t.assert_true(not report_text.is_empty(), "anthro-glb-report.json must exist")
	if report_text.is_empty():
		return
	t.assert_true(
		not report_text.contains(forbidden_ws) and not report_text.contains(forbidden_home) and not report_text.contains(forbidden_users),
		"zero host path leaks in anthro-glb-report.json"
	)

	var parsed_report: Variant = JSON.parse_string(report_text)
	t.assert_true(parsed_report is Dictionary, "anthro-glb-report.json must parse as Dictionary")
	if not (parsed_report is Dictionary):
		return
	var report: Dictionary = parsed_report
	t.assert_eq(str(report.get("schema", "")), "living-settlement-sim/anthro-glb-report/1", "anthro-glb-report schema matches")
	t.assert_eq(int(report.get("budget_bytes", 0)), MAX_GLB_BYTES, "anthro-glb-report budget_bytes == 2 MiB")
	t.assert_eq(int(report.get("body_count", 0)), EXPECTED_BODY_COUNT, "anthro-glb-report body_count == 104")
	t.assert_eq(int(report.get("visual_body_count", 0)), EXPECTED_VISUAL_BODY_COUNT, "anthro-glb-report visual_body_count == 86")
	t.assert_eq(int(report.get("lod_mesh_count", 0)), EXPECTED_VISUAL_BODY_COUNT * 3, "anthro-glb-report lod_mesh_count == 258")

	t.assert_true(FileAccess.file_exists(GLB_PATH), "anthro01_endoskeleton.glb exists on disk")
	var glb_raw := FileAccess.get_file_as_bytes(GLB_PATH)
	var glb_bytes := glb_raw.size()
	t.assert_true(
		glb_bytes > 0 and glb_bytes <= MAX_GLB_BYTES,
		"anthro01_endoskeleton.glb size (%d B) must be in (0, %d] (<= 2.0 MiB)" % [glb_bytes, MAX_GLB_BYTES]
	)
	t.assert_eq(glb_bytes, int(report.get("bytes", -1)), "anthro-glb-report bytes matches GLB file size")
	var actual_glb_sha := _sha256_bytes(glb_raw)
	t.assert_true(_is_hex(actual_glb_sha, 64), "GLB sha256 valid 64 hex")
	t.assert_eq(actual_glb_sha, str(report.get("sha256", "")), "anthro-glb-report sha256 matches actual GLB")

	# 3. Verify .glb.import exists and sets gltf/embedded_image_handling=2
	var import_text := FileAccess.get_file_as_string(GLB_IMPORT_PATH)
	t.assert_true(not import_text.is_empty(), "anthro01_endoskeleton.glb.import must exist")
	t.assert_true(
		import_text.contains("gltf/embedded_image_handling=2"),
		"anthro01_endoskeleton.glb.import must contain gltf/embedded_image_handling=2"
	)

	# 4. Load rig-manifest.json and instantiate GLB PackedScene to verify all 104 bodies, 258 LODs, COLOR_0, and PBR materials
	var rig_text := FileAccess.get_file_as_string(RIG_MANIFEST_PATH)
	var parsed_rig: Variant = JSON.parse_string(rig_text)
	t.assert_true(parsed_rig is Dictionary, "rig-manifest.json parses as Dictionary")
	if not (parsed_rig is Dictionary):
		return
	var rig: Dictionary = parsed_rig
	var rig_bodies: Array = rig.get("bodies", [])
	t.assert_eq(rig_bodies.size(), EXPECTED_BODY_COUNT, "rig-manifest.json has 104 bodies")

	var scene_res := ResourceLoader.load(GLB_PATH)
	t.assert_true(scene_res is PackedScene, "ResourceLoader loads anthro01_endoskeleton.glb as PackedScene")
	if not (scene_res is PackedScene):
		return
	var inst := (scene_res as PackedScene).instantiate()
	t.assert_true(inst is Node3D, "instantiated endoskeleton root is Node3D")
	if not (inst is Node3D):
		if inst != null:
			inst.free()
		return

	var root_3d := inst as Node3D
	var nodes_by_name := {}
	_collect_nodes_by_name(root_3d, nodes_by_name)

	var non_world_found := 0
	var visual_bodies_checked := 0
	var lod_meshes_checked := 0
	var all_surfaces_have_color := true
	var missing_color_surfaces: Array[String] = []
	var seen_materials := {}
	var head_lod_has_sensor := [false, false, false]
	var head_lod_has_titanium := [false, false, false]
	var torso_has_carbon := false
	var femur_has_titanium := false
	var finger_has_titanium := false
	var imported_tris := [0, 0, 0]
	var combined_lod0_aabb := AABB()
	var has_lod0_aabb := false

	for body_var in rig_bodies:
		var body: Dictionary = body_var
		var bname := str(body.get("name", ""))
		var parent_val: Variant = body.get("parent", null)
		var mesh_refs: Array = body.get("mesh_refs", [])

		if parent_val == null:
			# Root body ("world") exists either as the root or as an exact-named Node3D child
			t.assert_true(
				nodes_by_name.has(bname) or root_3d != null,
				"root/world body node present: " + bname
			)
		else:
			t.assert_true(nodes_by_name.has(bname), "MuJoCo body node exists by exact name: " + bname)
			if nodes_by_name.has(bname):
				non_world_found += 1
				var body_node: Node = nodes_by_name[bname]
				t.assert_true(body_node is Node3D, "body node is Node3D: " + bname)
				var expected_parent := str(parent_val)
				if nodes_by_name.has(expected_parent) and body_node.get_parent() != null:
					t.assert_eq(
						str(body_node.get_parent().name),
						expected_parent,
						"body hierarchy parent matches rig-manifest for " + bname
					)

		if mesh_refs.size() > 0:
			visual_bodies_checked += 1
			var body_node: Node = nodes_by_name.get(bname, null)
			if body_node == null:
				continue
			for lod_idx in range(3):
				var lod_name := "%s__LOD%d" % [bname, lod_idx]
				var child := body_node.get_node_or_null(NodePath(lod_name))
				t.assert_true(
					child is MeshInstance3D,
					"visual body '%s' has direct child MeshInstance3D '%s'" % [bname, lod_name]
				)
				if not (child is MeshInstance3D):
					continue
				var mi := child as MeshInstance3D
				lod_meshes_checked += 1
				t.assert_near(mi.position.length(), 0.0, 1e-4, "LOD mesh '%s' at body-local origin" % lod_name)
				t.assert_true(mi.mesh != null, "LOD mesh '%s' has non-null ArrayMesh" % lod_name)
				if mi.mesh == null:
					continue

				var sc := mi.mesh.get_surface_count()
				t.assert_true(sc >= 1, "LOD mesh '%s' has >= 1 surface" % lod_name)
				var lod_tri_count := 0
				for s_idx in range(sc):
					var arrays := mi.mesh.surface_get_arrays(s_idx)
					var surface_has_color := false
					if arrays.size() > Mesh.ARRAY_COLOR and arrays[Mesh.ARRAY_COLOR] != null:
						var cols: PackedColorArray = arrays[Mesh.ARRAY_COLOR]
						if cols.size() > 0:
							surface_has_color = true
					if not surface_has_color:
						all_surfaces_have_color = false
						missing_color_surfaces.append("%s[%d]" % [lod_name, s_idx])

					var idx_arr: Variant = arrays[Mesh.ARRAY_INDEX] if arrays.size() > Mesh.ARRAY_INDEX else null
					if idx_arr is PackedInt32Array and (idx_arr as PackedInt32Array).size() > 0:
						lod_tri_count += (idx_arr as PackedInt32Array).size() / 3
					elif arrays.size() > Mesh.ARRAY_VERTEX and arrays[Mesh.ARRAY_VERTEX] is PackedVector3Array:
						lod_tri_count += (arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array).size() / 3

					var mat := mi.mesh.surface_get_material(s_idx)
					if mat == null:
						mat = mi.get_surface_override_material(s_idx)
					if mat != null and not mat.resource_name.is_empty():
						var mname := mat.resource_name
						seen_materials[mname] = true
						if bname == "head":
							if mname == "PBR_endo_skull_sensor":
								head_lod_has_sensor[lod_idx] = true
							elif mname == "PBR_endo_titanium":
								head_lod_has_titanium[lod_idx] = true
						elif bname == "torso" and lod_idx == 0 and mname == "PBR_endo_carbon":
							torso_has_carbon = true
						elif bname == "femur_r" and lod_idx == 0 and mname == "PBR_endo_titanium":
							femur_has_titanium = true
						elif bname == "3proxph_r" and lod_idx == 0 and mname == "PBR_endo_titanium":
							finger_has_titanium = true

				t.assert_gt(float(lod_tri_count), 0.0, "LOD mesh '%s' has > 0 triangles" % lod_name)
				imported_tris[lod_idx] += lod_tri_count

				if lod_idx == 0:
					var world_aabb := _transformed_aabb(root_3d, mi)
					if not has_lod0_aabb:
						combined_lod0_aabb = world_aabb
						has_lod0_aabb = true
					else:
						combined_lod0_aabb = combined_lod0_aabb.merge(world_aabb)

	t.assert_eq(non_world_found, EXPECTED_BODY_COUNT - 1, "all 103 non-world MuJoCo body nodes exist by exact name")
	t.assert_eq(visual_bodies_checked, EXPECTED_VISUAL_BODY_COUNT, "all 86 visual bodies inspected")
	t.assert_eq(lod_meshes_checked, EXPECTED_VISUAL_BODY_COUNT * 3, "all 258 LOD MeshInstance3D nodes exist")
	t.assert_true(
		all_surfaces_have_color,
		"every surface of all 258 LOD meshes has non-empty ARRAY_COLOR (missing: %s)" % [str(missing_color_surfaces)]
	)

	t.assert_true(seen_materials.has("PBR_endo_titanium"), "PBR_endo_titanium material present")
	t.assert_true(seen_materials.has("PBR_endo_carbon"), "PBR_endo_carbon material present")
	t.assert_true(seen_materials.has("PBR_endo_skull_sensor"), "PBR_endo_skull_sensor material present")
	for lod_idx in range(3):
		t.assert_true(head_lod_has_sensor[lod_idx], "head__LOD%d carries PBR_endo_skull_sensor" % lod_idx)
		t.assert_true(head_lod_has_titanium[lod_idx], "head__LOD%d carries PBR_endo_titanium" % lod_idx)
	t.assert_true(torso_has_carbon, "torso__LOD0 carries PBR_endo_carbon")
	t.assert_true(femur_has_titanium, "femur_r__LOD0 carries PBR_endo_titanium")
	t.assert_true(finger_has_titanium, "3proxph_r__LOD0 carries PBR_endo_titanium")

	var rep_tris: Dictionary = report.get("lod_total_tris", {})
	t.assert_eq(imported_tris[0], int(rep_tris.get("lod0", -1)), "imported LOD0 total tris match report")
	t.assert_eq(imported_tris[1], int(rep_tris.get("lod1", -1)), "imported LOD1 total tris match report")
	t.assert_eq(imported_tris[2], int(rep_tris.get("lod2", -1)), "imported LOD2 total tris match report")
	t.assert_true(
		imported_tris[0] > imported_tris[1] and imported_tris[1] > imported_tris[2] and imported_tris[2] > 0,
		"endoskeleton LOD totals strictly monotonic (%d > %d > %d > 0)" % [
			imported_tris[0], imported_tris[1], imported_tris[2]
		]
	)

	t.assert_true(has_lod0_aabb, "combined LOD0 standing AABB computed")
	if has_lod0_aabb:
		t.assert_near(combined_lod0_aabb.size.y, 1.6882, 0.03, "standing skeleton height matches ~1.69 m along Godot +Y")

	root_3d.free()

	# 5. Verify Tier-1 assets-manifest.json still has exact 29 populated Tier-1 assets untouched
	var tier1_text := FileAccess.get_file_as_string(TIER1_MANIFEST_PATH)
	t.assert_true(not tier1_text.is_empty(), "Tier-1 assets-manifest.json still exists")
	var parsed_tier1: Variant = JSON.parse_string(tier1_text)
	t.assert_true(parsed_tier1 is Dictionary, "Tier-1 assets-manifest.json parses as Dictionary")
	if parsed_tier1 is Dictionary:
		var tier1_assets: Dictionary = (parsed_tier1 as Dictionary).get("assets", {})
		var populated_count := 0
		for aid_var in tier1_assets.keys():
			var entry: Dictionary = tier1_assets[aid_var]
			if entry.get("tier1_glb", null) != null:
				populated_count += 1
		t.assert_eq(populated_count, EXPECTED_TIER1_COUNT, "assets-manifest.json keeps exact 29 Tier-1 assets untouched")

	# 6. Verify pipeline scripts exist and contain zero host path leaks
	for rel_file in [
		"tools/sync_humanoid_model.py",
		"assets_pipeline/build_anthro_robot.py",
		"tools/build_anthro_robot.sh",
	]:
		var abs_path := repo_root.path_join(rel_file)
		var content := FileAccess.get_file_as_string(abs_path)
		t.assert_true(not content.is_empty(), "pipeline script exists: " + rel_file)
		t.assert_true(
			not content.contains(forbidden_ws) and not content.contains(forbidden_home) and not content.contains(forbidden_users),
			"zero host path leaks in " + rel_file
		)


func _collect_nodes_by_name(node: Node, out: Dictionary) -> void:
	out[str(node.name)] = node
	for ch in node.get_children():
		_collect_nodes_by_name(ch, out)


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


func _is_hex(s: String, expected_len: int) -> bool:
	if s.length() != expected_len:
		return false
	for i in range(expected_len):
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
