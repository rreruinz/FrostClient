-- Misc tab, right panel
return function(ui, page)
	local p = ui.panel(page, 2, "Extra")
	ui.dropdown(p, "Example list", { "One", "Two", "Three" }, "One")
	ui.button(p, "Example button")
end
