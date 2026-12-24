-- World tab, right panel
return function(ui, page)
	local p = ui.panel(page, 2, "Extra")
	ui.checkbox(p, "Example toggle", false)
end
