# Getting started

## Install in an existing project

1. Copy `addons/sg_time_manager/` into your project's `addons/` directory.
2. Enable **SG | Time Manager** under **Project → Project Settings → Plugins**. The plugin registers the `TimeManager` Autoload. Reload the project if Godot cannot resolve the Autoload or add-on classes after activation.

The Autoload runs without scene nodes. It starts on day 1 at 08:00 and advances one game second per real second by default.

If the plugin reports an Autoload name conflict, free the `TimeManager` name and enable the plugin again. To uninstall, disable the plugin and clear game references before deleting the package.

## Run a clock

Attach this script to a `Node` in your current scene. Run the scene with **F6** and look in **Output** for `08:00:00` and a line each time the in-game minute changes.

```gdscript
extends Node

func _ready() -> void:
	var settings: TimeSettings = TimeSettings.new()
	settings.rate_mode = TimeSettings.RateMode.DAY_NIGHT
	settings.day_duration_minutes = 20.0
	settings.night_duration_minutes = 10.0
	if TimeManager.start_new_game(settings) != OK:
		push_error("Invalid clock settings")
		return
	TimeManager.minute_changed.connect(_on_minute_changed)
	print(TimeManager.get_formatted_time(true))

func _on_minute_changed(_hour: int, _minute: int) -> void:
	print(TimeManager.get_formatted_time(true))
```

In a game, call `start_new_game()` once when starting a new session. The Autoload keeps time across scene changes and copies the settings it receives. To load a saved session, call [`restore_state()`](time-and-scheduling.md#save-and-restore-state) from your game bootstrap code.

Next, see [clock, calendar and scheduling](time-and-scheduling.md) or [3D lighting and preview](lighting.md).
