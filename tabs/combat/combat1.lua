-- Combat tab, left panel
return function(ui, page)
	local p = ui.panel(page, 1, "Main")
	ui.checkbox(p, "Enable feature", true, nil, { key = Enum.UserInputType.MouseButton2, mode = "Hold" })
	ui.colorPicker(p, "Ring color", Color3.fromRGB(222, 228, 235))
	ui.checkbox(p, "Option one", false)
	ui.checkbox(p, "Option two", true)
	ui.checkbox(p, "Option three", true)
	ui.slider(p, "Smoothing", 0, 100, 65)
	ui.slider(p, "Size", 0, 100, 12)
	ui.slider(p, "Range", 0, 100, 80)
	ui.dropdown(p, "Mode", { "Default", "Smooth", "Sharp" }, "Default")
end
