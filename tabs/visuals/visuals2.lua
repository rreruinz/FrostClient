-- Visuals tab, right panel
return function(ui, page)
	local p = ui.panel(page, 2, "Appearance")
	ui.checkbox(p, "Example toggle", true)
	ui.colorPicker(p, "Example color", Color3.fromRGB(132, 177, 168))
end
