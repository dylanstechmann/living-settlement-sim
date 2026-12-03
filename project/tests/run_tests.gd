extends SceneTree

const TESTS_DIR := "res://tests"
const HARNESS_SCRIPT := preload("res://tests/test_harness.gd")
const SYNCED_FLAG := "--class-cache-synced"

var _suites_executed: bool = false


func _initialize() -> void:
	if _maybe_refresh_class_cache_and_reexec():
		_suites_executed = true
		return


func _process(_delta: float) -> bool:
	if _suites_executed:
		return true
	_suites_executed = true
	_run_all_suites()
	return true


func _run_all_suites() -> void:
	var test_files := _discover_test_files()
	if test_files.is_empty():
		printerr("FAIL: no test_*.gd suites found under %s" % TESTS_DIR)
		quit(1)
		return

	var suites_passed := 0
	var suites_failed := 0
	var total_passed := 0
	var total_failed := 0

	for file_name in test_files:
		var script_path := "%s/%s" % [TESTS_DIR, file_name]
		var script: Script = ResourceLoader.load(script_path)
		if script == null or not script.can_instantiate():
			printerr("FAIL: %s (could not load or instantiate script)" % file_name)
			suites_failed += 1
			total_failed += 1
			continue

		var suite: Variant = script.new()
		if suite == null or not suite.has_method("run"):
			printerr("FAIL: %s (missing run(t) method)" % file_name)
			suites_failed += 1
			total_failed += 1
			continue

		var harness := HARNESS_SCRIPT.new()
		harness.tree = self
		harness.current_suite = file_name

		var initial_children := root.get_children()
		suite.run(harness)
		_cleanup_spawned_nodes(initial_children)

		total_passed += harness.assertions_passed
		total_failed += harness.assertions_failed

		if harness.has_failures():
			suites_failed += 1
			printerr("FAIL: %s (%d failed / %d passed)" % [
				file_name,
				harness.assertions_failed,
				harness.assertions_passed,
			])
			for err_msg in harness.failures:
				printerr("  - %s" % err_msg)
		else:
			suites_passed += 1
			print("PASS: %s (%d assertions)" % [file_name, harness.assertions_passed])

	print("SUMMARY: %d/%d suites passed (%d assertions passed, %d failed)" % [
		suites_passed,
		suites_passed + suites_failed,
		total_passed,
		total_failed,
	])

	if suites_failed > 0 or total_failed > 0:
		quit(1)
	else:
		quit(0)


func _maybe_refresh_class_cache_and_reexec() -> bool:
	if OS.get_cmdline_user_args().has(SYNCED_FLAG):
		return false
	if not FileAccess.file_exists("res://project.godot"):
		return false

	var disk_classes := _scan_disk_class_names("res://")
	var cached_classes := {}
	for entry in ProjectSettings.get_global_class_list():
		cached_classes[str(entry.get("class", ""))] = str(entry.get("path", ""))

	if _class_maps_equal(disk_classes, cached_classes):
		return false

	var project_dir := ProjectSettings.globalize_path("res://")
	var exe := OS.get_executable_path()
	var import_out: Array = []
	var import_code := OS.execute(exe, ["--headless", "--path", project_dir, "--import", "--quit"], import_out, true)
	if import_code != 0:
		printerr("WARN: --import exited with code %d" % import_code)
		for chunk in import_out:
			var text := str(chunk).strip_edges()
			if not text.is_empty():
				printerr(text)

	var run_out: Array = []
	var exit_code := OS.execute(
		exe,
		["--headless", "--path", project_dir, "--script", "res://tests/run_tests.gd", "--", SYNCED_FLAG],
		run_out,
		true
	)
	for chunk in run_out:
		var text := str(chunk).strip_edges()
		if not text.is_empty():
			print(text)
	quit(exit_code)
	return true


func _scan_disk_class_names(dir_path: String) -> Dictionary:
	var found := {}
	var dir := DirAccess.open(dir_path)
	if dir == null:
		return found
	dir.list_dir_begin()
	var name := dir.get_next()
	while name != "":
		if name.begins_with("."):
			name = dir.get_next()
			continue
		var full_path := dir_path.path_join(name)
		if dir.current_is_dir():
			var sub := _scan_disk_class_names(full_path)
			for k in sub.keys():
				found[k] = sub[k]
		elif name.ends_with(".gd"):
			var cls := _extract_class_name(full_path)
			if not cls.is_empty():
				found[cls] = full_path
		name = dir.get_next()
	dir.list_dir_end()
	return found


func _extract_class_name(script_path: String) -> String:
	var file := FileAccess.open(script_path, FileAccess.READ)
	if file == null:
		return ""
	while not file.eof_reached():
		var line := file.get_line().strip_edges()
		if line.begins_with("class_name "):
			var rest := line.substr("class_name ".length()).strip_edges()
			var hash_idx := rest.find("#")
			if hash_idx >= 0:
				rest = rest.substr(0, hash_idx).strip_edges()
			var parts := rest.split(" ", false)
			if parts.size() > 0:
				return parts[0]
	return ""


func _class_maps_equal(a: Dictionary, b: Dictionary) -> bool:
	if a.size() != b.size():
		return false
	for k in a.keys():
		if not b.has(k) or b[k] != a[k]:
			return false
	return true


func _discover_test_files() -> Array[String]:
	var files: Array[String] = []
	var dir := DirAccess.open(TESTS_DIR)
	if dir == null:
		return files
	dir.list_dir_begin()
	var name := dir.get_next()
	while name != "":
		if not dir.current_is_dir():
			if name.begins_with("test_") and name.ends_with(".gd") and name != "test_harness.gd":
				files.append(name)
		name = dir.get_next()
	dir.list_dir_end()
	files.sort()
	return files


func _cleanup_spawned_nodes(initial_children: Array[Node]) -> void:
	var current_children := root.get_children()
	for child in current_children:
		if not initial_children.has(child) and is_instance_valid(child):
			root.remove_child(child)
			child.free()
