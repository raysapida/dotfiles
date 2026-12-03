local last_bg = nil
local function sync_appearance()
  local is_mac = vim.fn.has('macunix') == 1
  local bg
  if is_mac then
    local appearance = vim.fn.system({ 'defaults', 'read', '-g', 'AppleInterfaceStyle' }):gsub("%s+", "")
    bg = appearance == "Dark" and "dark" or "light"
  elseif vim.fn.executable("omarchy") == 1 then
    bg = vim.trim(vim.fn.system({ "omarchy", "theme", "color", "mode" }))
    if vim.v.shell_error ~= 0 or (bg ~= "light" and bg ~= "dark") then return end
  else
    return
  end
  if bg == last_bg then return end
  last_bg = bg
  vim.o.background = bg
  vim.cmd.colorscheme("gruvbox")
  local sync_theme = vim.fn.expand('~/.dotfiles/bin/sync-theme')
  if is_mac and vim.fn.executable(sync_theme) == 1 then
    vim.fn.jobstart({ sync_theme })
  end
end

sync_appearance()

vim.api.nvim_create_autocmd("FocusGained", {
  callback = sync_appearance,
})
