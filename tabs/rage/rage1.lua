-- Rage tab, left panel
return function(ui, page)
	local p = ui.panel(page, 1, "Main")
	ui.checkbox(p, "Example toggle", false)
	ui.button(p, "Example button")
end
