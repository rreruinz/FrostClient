-- Combat tab, right panel
return function(ui, page)
	local p = ui.panel(page, 2, "Extra")
	ui.checkbox(p, "Enable extra", true, nil, { key = Enum.KeyCode.X, mode = "Toggle" })
	ui.colorPicker(p, "Indicator", Color3.fromRGB(132, 177, 168))
	ui.slider(p, "Radius", 0, 100, 27)
	ui.checkbox(p, "Option four", false)
	ui.checkbox(p, "Option five", false)
	ui.checkbox(p, "Option six", true)
	ui.slider(p, "Strength", 0, 100, 50)
	ui.slider(p, "Distance", 0, 100, 43)
	ui.dropdown(p, "Style", { "Circle", "Square", "None" }, "Circle")
end
