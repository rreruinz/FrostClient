-- Misc tab, left panel
return function(ui, page)
	local p = ui.panel(page, 1, "Main")
	ui.checkbox(p, "Example toggle", false)
	ui.slider(p, "Example slider", 0, 100, 50)
end
