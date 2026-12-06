extends RefCounted

const MANIFEST_PATH := "res://data/pbr-textures-manifest.json"
const MAX_TOTAL_WEBP_BYTES := 3670016  # 3.5 MiB
const MAX_CONCEPT_BYTES := 184320      # 180 KiB
const MAX_ALL_CONCEPTS_BYTES := 3670016  # 3.5 MiB (26 studio concepts)

const REQUIRED_TEXTURE_IDS := [
	"lab_concrete_floor",
	"lab_wall_panel",
	"atrium_ceiling_acoustic",
	"florida_grass_soil",
	"lunar_regolith",
	"mars_regolith",
	"orbital_hull_deck",
]

const REQUIRED_MAP_KINDS := [
	"albedo",
	"normal",
	"roughness",
]

const REQUIRED_CONCEPT_IDS := [
	"researcher_avatar",
	"robot_atlas_01",
	"robot_pocketpal_02",
	"animal_rover_01",
	"animal_clover_02",
	"offworld_fission_pod",
	"florida_pine_tree",
	"bioprinting_bench",
	"regen_incubator_bench",
	"artificial_womb_bench",
	"diaper_machine_m01_gantry",
	"drone_printer_r2",
	"lab_workbench",
	"hydro_rack_4tier",
	"kitchen_galley",
	"weightlifting_rack",
	"surface_hatch_house",
	"offworld_airlock_collar",
	"air_scrubber_unit",
	"water_cistern_200l",
	"solar_panel_row_5kw",
	"battery_cabinet_20kwh",
	"robot_charger_pad",
	"storage_shelf",
	"animal_pen_shelter",
	"surface_shed_module",
]


func run(t: TestHarness) -> void:
	var forbidden_ws := "/" + "workspace/"
	var forbidden_home := "/" + "home/" + "vscode/"
	var forbidden_users := "/" + "Users/"
	var repo_root := ProjectSettings.globalize_path("res://..").simplify_path()

	# 1) Manifest existence, schema, and host-path hygiene
	var manifest_text := FileAccess.get_file_as_string(MANIFEST_PATH)
	t.assert_true(not manifest_text.is_empty(), "pbr-textures-manifest.json must exist")
	if not manifest_text.is_empty():
		t.assert_true(
			not manifest_text.contains(forbidden_ws) and not manifest_text.contains(forbidden_home) and not manifest_text.contains(forbidden_users),
			"zero host path leaks in pbr-textures-manifest.json"
		)
		var parsed: Variant = JSON.parse_string(manifest_text)
		t.assert_true(parsed is Dictionary, "pbr-textures-manifest.json parses as Dictionary")
		if parsed is Dictionary:
			var manifest: Dictionary = parsed
			t.assert_eq(manifest.get("schema", ""), "living-settlement-sim/pbr-textures-manifest/1", "pbr-textures-manifest schema pin")
			t.assert_eq(int(manifest.get("texture_set_count", -1)), REQUIRED_TEXTURE_IDS.size(), "texture_set_count == 7")

			var declared_total := int(manifest.get("total_bytes", -1))
			t.assert_true(
				declared_total > 0 and declared_total <= MAX_TOTAL_WEBP_BYTES,
				"manifest total_bytes (%d) must be in (0, %d] (<= 3.5 MiB)" % [declared_total, MAX_TOTAL_WEBP_BYTES]
			)

			var textures_var: Variant = manifest.get("textures", null)
			t.assert_true(textures_var is Dictionary, "manifest textures dict present")
			if textures_var is Dictionary:
				var textures: Dictionary = textures_var
				t.assert_eq(textures.size(), REQUIRED_TEXTURE_IDS.size(), "manifest contains exactly 7 texture sets")

				var actual_total_bytes := 0
				for tex_id in REQUIRED_TEXTURE_IDS:
					t.assert_true(textures.has(tex_id), "manifest includes required texture set: " + tex_id)
					if not textures.has(tex_id):
						continue
					var entry: Dictionary = textures[tex_id]

					t.assert_gt(float(entry.get("uv1_triplanar_scale", 0.0)), 0.0, "uv1_triplanar_scale > 0 on " + tex_id)
					t.assert_gt(float(entry.get("normal_scale", 0.0)), 0.0, "normal_scale > 0 on " + tex_id)
					var rb := float(entry.get("roughness_base", -1.0))
					t.assert_true(rb > 0.0 and rb <= 1.0, "roughness_base in (0, 1] on " + tex_id)
					var mb := float(entry.get("metallic_base", -1.0))
					t.assert_true(mb >= 0.0 and mb <= 1.0, "metallic_base in [0, 1] on " + tex_id)

					var entry_size: Variant = entry.get("size_px", null)
					t.assert_true(
						entry_size is Array and (entry_size as Array).size() == 2 and int((entry_size as Array)[0]) == 1024 and int((entry_size as Array)[1]) == 1024,
						"size_px == [1024, 1024] on " + tex_id
					)

					var maps_var: Variant = entry.get("maps", null)
					t.assert_true(maps_var is Dictionary, "maps dict present on " + tex_id)
					var maps: Dictionary = maps_var if maps_var is Dictionary else {}
					var set_bytes := 0

					for kind in REQUIRED_MAP_KINDS:
						var expected_res_path := "res://assets/textures/%s_%s.webp" % [tex_id, kind]
						t.assert_eq(str(entry.get(kind, "")), expected_res_path, "%s.%s path matches convention" % [tex_id, kind])
						t.assert_true(maps.has(kind) and maps[kind] is Dictionary, "maps.%s present on %s" % [kind, tex_id])
						if not (maps.has(kind) and maps[kind] is Dictionary):
							continue
						var map_meta: Dictionary = maps[kind]
						t.assert_eq(str(map_meta.get("path", "")), expected_res_path, "maps.%s.path matches on %s" % [kind, tex_id])

						var map_sz: Variant = map_meta.get("size_px", null)
						t.assert_true(
							map_sz is Array and (map_sz as Array).size() == 2 and int((map_sz as Array)[0]) == 1024 and int((map_sz as Array)[1]) == 1024,
							"maps.%s.size_px == [1024, 1024] on %s" % [kind, tex_id]
						)

						var expected_sha := str(map_meta.get("sha256", ""))
						t.assert_true(_is_hex_sha256(expected_sha), "64-hex sha256 on %s_%s" % [tex_id, kind])
						var expected_bytes := int(map_meta.get("bytes", 0))
						t.assert_gt(float(expected_bytes), 0.0, "bytes > 0 on %s_%s" % [tex_id, kind])

						t.assert_true(FileAccess.file_exists(expected_res_path), "WebP file exists on disk: " + expected_res_path)
						if FileAccess.file_exists(expected_res_path):
							var raw := FileAccess.get_file_as_bytes(expected_res_path)
							t.assert_eq(raw.size(), expected_bytes, "disk byte size matches manifest on %s_%s" % [tex_id, kind])
							var actual_sha := _sha256_bytes(raw)
							t.assert_eq(actual_sha, expected_sha, "disk SHA-256 matches manifest on %s_%s" % [tex_id, kind])
							set_bytes += raw.size()
							actual_total_bytes += raw.size()

							# Verify Godot .webp.import sidecar exists with mipmaps & lossy WebP compression settings
							var import_path := expected_res_path + ".import"
							t.assert_true(FileAccess.file_exists(import_path), "Godot .import sidecar exists for %s_%s" % [tex_id, kind])
							if FileAccess.file_exists(import_path):
								var import_txt := FileAccess.get_file_as_string(import_path)
								t.assert_true(import_txt.contains("mipmaps/generate=true"), "mipmaps/generate=true set on %s_%s.webp.import" % [tex_id, kind])
								t.assert_true(import_txt.contains("compress/mode=1"), "compress/mode=1 set on %s_%s.webp.import" % [tex_id, kind])
								t.assert_true(import_txt.contains("detect_3d/compress_to=0"), "detect_3d/compress_to=0 set on %s_%s.webp.import" % [tex_id, kind])

							# Verify ResourceLoader loads as 1024x1024 Texture2D
							var tex_res := ResourceLoader.load(expected_res_path)
							t.assert_true(tex_res is Texture2D, "ResourceLoader loads Texture2D for " + expected_res_path)
							if tex_res is Texture2D:
								var tex2d := tex_res as Texture2D
								t.assert_eq(tex2d.get_width(), 1024, "Texture2D width == 1024 on %s_%s" % [tex_id, kind])
								t.assert_eq(tex2d.get_height(), 1024, "Texture2D height == 1024 on %s_%s" % [tex_id, kind])

					t.assert_eq(int(entry.get("total_bytes", -1)), set_bytes, "per-set total_bytes matches sum of 3 maps on " + tex_id)

				t.assert_eq(actual_total_bytes, declared_total, "manifest total_bytes matches exact sum of all 21 WebP files")
				t.assert_true(
					actual_total_bytes > 0 and actual_total_bytes <= MAX_TOTAL_WEBP_BYTES,
					"actual 21 WebP files total (%d bytes) <= 3.5 MiB (%d bytes)" % [actual_total_bytes, MAX_TOTAL_WEBP_BYTES]
				)

	# 2) Track B concept turnaround images & prompts.json
	var prompts_path := repo_root.path_join("assets_pipeline/concepts/prompts.json")
	var prompts_text := FileAccess.get_file_as_string(prompts_path)
	t.assert_true(not prompts_text.is_empty(), "assets_pipeline/concepts/prompts.json must exist")
	if not prompts_text.is_empty():
		t.assert_true(_is_pure_ascii(prompts_text), "assets_pipeline/concepts/prompts.json must be pure ASCII")
		t.assert_true(
			not prompts_text.contains(forbidden_ws) and not prompts_text.contains(forbidden_home) and not prompts_text.contains(forbidden_users),
			"zero host path leaks in assets_pipeline/concepts/prompts.json"
		)
		var parsed_prompts: Variant = JSON.parse_string(prompts_text)
		t.assert_true(parsed_prompts is Dictionary, "prompts.json parses as Dictionary")
		if parsed_prompts is Dictionary:
			var pdict: Dictionary = parsed_prompts
			t.assert_eq(pdict.get("schema", ""), "living-settlement-sim/concepts/1", "prompts.json schema pin")
			var concepts_var: Variant = pdict.get("concepts", null)
			t.assert_true(concepts_var is Array, "prompts.json concepts array present")
			if concepts_var is Array:
				var concepts_by_id := {}
				for item in concepts_var:
					if item is Dictionary:
						concepts_by_id[str((item as Dictionary).get("asset_id", ""))] = item
				t.assert_eq(concepts_by_id.size(), REQUIRED_CONCEPT_IDS.size(), "prompts.json lists all 26 studio concepts")

				var total_concept_bytes := 0
				for cid in REQUIRED_CONCEPT_IDS:
					t.assert_true(concepts_by_id.has(cid), "prompts.json includes concept: " + cid)
					if not concepts_by_id.has(cid):
						continue
					var centry: Dictionary = concepts_by_id[cid]
					var rel_img := str(centry.get("concept_image", ""))
					t.assert_eq(rel_img, "assets_pipeline/concepts/%s.jpg" % cid, "concept_image relative path on " + cid)
					t.assert_gt(float(centry.get("target_height_m", 0.0)), 0.0, "target_height_m > 0 on " + cid)
					t.assert_gt(float(centry.get("target_lod0_tris", 0)), 0.0, "target_lod0_tris > 0 on " + cid)
					t.assert_eq(str(centry.get("recommended_backend", "")), "hunyuan3d", "recommended_backend == hunyuan3d on " + cid)
					t.assert_true(not str(centry.get("prompt", "")).is_empty(), "non-empty prompt on " + cid)
					t.assert_true(not str(centry.get("rigging_notes", "")).is_empty(), "non-empty rigging_notes on " + cid)

					var abs_img := repo_root.path_join(rel_img)
					t.assert_true(FileAccess.file_exists(abs_img), "concept JPEG exists on disk: " + rel_img)
					if FileAccess.file_exists(abs_img):
						var jpg_bytes := FileAccess.get_file_as_bytes(abs_img)
						t.assert_true(
							jpg_bytes.size() > 0 and jpg_bytes.size() <= MAX_CONCEPT_BYTES,
							"concept %s size (%d bytes) <= 180 KiB (%d)" % [cid, jpg_bytes.size(), MAX_CONCEPT_BYTES]
						)
						total_concept_bytes += jpg_bytes.size()
						var img := Image.load_from_file(abs_img)
						t.assert_true(img != null and not img.is_empty(), "concept %s decodes cleanly as Image" % cid)
						if img != null and not img.is_empty():
							t.assert_eq(img.get_width(), 1024, "concept %s width == 1024" % cid)
							t.assert_eq(img.get_height(), 1024, "concept %s height == 1024" % cid)

				t.assert_true(
					total_concept_bytes > 0 and total_concept_bytes < MAX_ALL_CONCEPTS_BYTES,
					"all 26 concepts total (%d bytes) < 3.5 MiB (%d)" % [total_concept_bytes, MAX_ALL_CONCEPTS_BYTES]
				)

	# 3) Pipeline script & .gitignore hygiene
	var builder_text := FileAccess.get_file_as_string(repo_root.path_join("assets_pipeline/build_pbr_textures.py"))
	t.assert_true(not builder_text.is_empty(), "assets_pipeline/build_pbr_textures.py must exist")
	if not builder_text.is_empty():
		t.assert_true(
			not builder_text.contains(forbidden_ws) and not builder_text.contains(forbidden_home) and not builder_text.contains(forbidden_users),
			"zero host path leaks in assets_pipeline/build_pbr_textures.py"
		)

	var gitignore_text := FileAccess.get_file_as_string(repo_root.path_join(".gitignore"))
	t.assert_true(gitignore_text.contains("assets_pipeline/raw_textures/"), ".gitignore ignores assets_pipeline/raw_textures/")
	t.assert_true(gitignore_text.contains("assets_pipeline/raw_ai_glb/"), ".gitignore ignores assets_pipeline/raw_ai_glb/")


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


func _is_pure_ascii(s: String) -> bool:
	for i in range(s.length()):
		if s.unicode_at(i) >= 128:
			return false
	return true


func _sha256_bytes(data: PackedByteArray) -> String:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(data)
	return ctx.finish().hex_encode()
