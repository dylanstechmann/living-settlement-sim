class_name TestHarness
extends RefCounted

var tree: SceneTree = null
var current_suite: String = ""
var assertions_passed: int = 0
var assertions_failed: int = 0
var failures: Array[String] = []


func fail(msg: String) -> void:
	assertions_failed += 1
	failures.append(msg)


func has_failures() -> bool:
	return assertions_failed > 0


func assert_true(cond: bool, msg: String = "") -> void:
	if cond:
		assertions_passed += 1
	else:
		fail("assert_true failed: %s" % msg)


func assert_false(cond: bool, msg: String = "") -> void:
	if not cond:
		assertions_passed += 1
	else:
		fail("assert_false failed: %s" % msg)


func _values_equal(a: Variant, b: Variant) -> bool:
	var ta := typeof(a)
	var tb := typeof(b)
	if ta == tb:
		return a == b
	if (ta == TYPE_INT or ta == TYPE_FLOAT) and (tb == TYPE_INT or tb == TYPE_FLOAT):
		return float(a) == float(b)
	return false


func assert_eq(a: Variant, b: Variant, msg: String = "") -> void:
	if _values_equal(a, b):
		assertions_passed += 1
	else:
		fail("assert_eq failed (%s): expected %s (%s), got %s (%s)" % [
			msg,
			str(b),
			type_string(typeof(b)),
			str(a),
			type_string(typeof(a)),
		])


func assert_near(a: float, b: float, eps: float, msg: String = "") -> void:
	if is_nan(a) or is_nan(b) or is_inf(a) or is_inf(b):
		fail("assert_near failed (%s): non-finite value a=%s b=%s" % [msg, str(a), str(b)])
		return
	if absf(a - b) <= eps:
		assertions_passed += 1
	else:
		fail("assert_near failed (%s): |%s - %s| = %s > %s" % [
			msg,
			str(a),
			str(b),
			str(absf(a - b)),
			str(eps),
		])


func assert_gt(a: float, b: float, msg: String = "") -> void:
	if is_nan(a) or is_nan(b):
		fail("assert_gt failed (%s): NaN value a=%s b=%s" % [msg, str(a), str(b)])
		return
	if a > b:
		assertions_passed += 1
	else:
		fail("assert_gt failed (%s): expected %s > %s" % [msg, str(a), str(b)])


func assert_contains(haystack: Variant, needle: Variant, msg: String = "") -> void:
	var found := false
	if haystack is String:
		found = haystack.contains(str(needle))
	elif haystack is Array:
		found = haystack.has(needle)
	elif haystack is Dictionary:
		found = haystack.has(needle)
	if found:
		assertions_passed += 1
	else:
		fail("assert_contains failed (%s): needle %s not found in %s" % [
			msg,
			str(needle),
			str(haystack),
		])
