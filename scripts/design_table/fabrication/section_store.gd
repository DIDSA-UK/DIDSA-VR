extends RefCounted
## The sections used last, the favourites, how bars are bought and sawn, and whether an open frame is shown in the world: kept in a file beside the app's settings, for every part. As the app's
## `section_preferences.dart` and the BuyingSettings of `cut_list.dart`.

const FrameState := preload("res://scripts/design_table/fabrication/frame_state.gd")
const Settings := preload("res://scripts/app_settings.gd")
const MOST_RECENT := 8
const MOST_STOCK_MM := 1e6 ## the most the server takes, as the two below
const MOST_KERF_MM := 100.0
const MOST_TRIM_MM := 1e4
const USUAL := {"stock_mm": 6000.0, "by_section": {}, "kerf_mm": 3.0, "trim_mm": 0.0}

var recent: Array = [] ## choices, the last one first
var favourites: Array = []
var in_world := true ## an open frame is shown at true size in the world, too
var buying := USUAL.duplicate(true) ## as the server takes it


static func path() -> String:
	return Settings.path().get_basename() + "_sections.json"


static func read() -> RefCounted:
	var store: RefCounted = new()
	var text := FileAccess.get_file_as_string(path()) if FileAccess.file_exists(path()) else ""
	var json := JSON.new()
	if json.parse(text) == OK and json.data is Dictionary: # (else it is damaged, or not there yet)
		store.recent = _choices(json.data.get("recent"))
		store.favourites = _choices(json.data.get("favourites"))
		store.in_world = json.data.get("in_world") != false
		var stored: Variant = json.data.get("buying")
		if stored is Dictionary:
			# One the server refuses would keep the whole list away.
			for one in [["stock_mm", MOST_STOCK_MM], ["kerf_mm", MOST_KERF_MM], ["trim_mm", MOST_TRIM_MM]]:
				var v := FrameState.number(stored.get(one[0]), -1.0)
				if v >= 0.0 and v <= one[1]:
					store.buying[one[0]] = v
			if stored.get("by_section") is Dictionary:
				for section in stored["by_section"]:
					store.set_lengths(section, stored["by_section"][section], false)
	return store


static func _choices(from: Variant) -> Array:
	if not from is Array:
		return []
	return from.filter(func(c: Variant) -> bool: return c is Dictionary and c.get("section") is Dictionary and c["section"].get("dims") is Dictionary and c["section"].has_all(["name", "shape", "family"]))


func write() -> void:
	var file := FileAccess.open(path(), FileAccess.WRITE)
	if file != null:
		file.store_string(JSON.stringify({"recent": recent, "favourites": favourites, "buying": buying, "in_world": in_world}))


static func index_in(choices: Array, choice: Dictionary) -> int:
	return choices.find_custom(func(c: Dictionary) -> bool: return FrameState.same_json(c, choice))


func used(choice: Dictionary) -> void:
	recent = [choice] + recent.filter(func(c: Dictionary) -> bool: return not FrameState.same_json(c, choice))
	recent.resize(mini(recent.size(), MOST_RECENT))
	write()


func is_favourite(choice: Dictionary) -> bool:
	return index_in(favourites, choice) >= 0


func set_favourite(choice: Dictionary, on: bool) -> void:
	favourites = favourites.filter(func(c: Dictionary) -> bool: return not FrameState.same_json(c, choice)) + ([choice] if on else [])
	write()


func set_in_world(on: bool) -> void:
	in_world = on
	write()


func set_buying(key: String, mm: float) -> void:
	buying[key] = mm
	write()


func lengths_of(section: String) -> Array:
	return buying["by_section"].get(section, [buying["stock_mm"]])


func set_lengths(section: String, lengths: Variant, save := true) -> void:
	## The bars that one section is bought in. None, or only the usual one, takes its own away.
	var its: Array = lengths.filter(func(l: Variant) -> bool: return (l is float or l is int) and l > 0 and l <= MOST_STOCK_MM).map(func(l: Variant) -> float: return float(l)) if lengths is Array else []
	if its.is_empty() or its == [buying["stock_mm"]]:
		buying["by_section"].erase(section)
	else:
		buying["by_section"][section] = its.slice(0, 20)
	if save:
		write()


static func read_lengths(text: String) -> Array:
	## "6100, 7500" as lengths, short to long; [] when it is none. A decimal comma has no space after it.
	var words := RegEx.create_from_string("[;\\s]+|,(?!\\d)|,(?=\\d{3})").sub(text, " ", true).split(" ", false)
	var out := {}
	for w in words:
		var word := w.replace(",", ".")
		if not word.is_valid_float() or word.to_float() <= 0.0 or word.to_float() > MOST_STOCK_MM:
			return []
		out[word.to_float()] = true
	var lengths := out.keys()
	lengths.sort()
	return lengths if lengths.size() <= 20 else []
