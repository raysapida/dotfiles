-- Read-only viewer for pr-review finding windows: the user's normal nvim config, minus
-- language servers, plus the finding's note.
--
-- Language servers are off because ruby-lsp in particular answers requests nvim has already
-- dropped, which surfaces as `LSP[ruby_lsp]: Error NO_RESULT_CALLBACK_FOUND` and a stall.
--
-- The note (PR_REVIEW_NOTE: title line, then body) is shown with built-ins only:
--   * a diagnostic under each flagged line (virtual lines + sign, coloured by severity)
--   * a floating box at the top right, opened on the left pane at startup
--   <leader>? / :Note toggles the box, <Esc> closes it, <leader>R / :Review opens the full
--   report (PR_REVIEW_REPORT) in a new tab.
local init = vim.fn.stdpath('config') .. '/init.lua'
if vim.fn.filereadable(init) == 1 then
  vim.cmd('source ' .. vim.fn.fnameescape(init))
end
pcall(vim.lsp.enable, { 'ruby_lsp', 'pyright', 'clangd', 'ts_ls', 'lua_ls', 'yamlls', 'gopls', 'rust_analyzer' }, false)
-- Anything started some other way (lspconfig .setup, plugins): stop it as soon as it attaches.
vim.api.nvim_create_autocmd('LspAttach', {
  callback = function(args)
    vim.schedule(function()
      local client = vim.lsp.get_client_by_id(args.data.client_id)
      if client then client:stop(true) end
    end)
  end,
})

-- Defined even without a note so the -c calls never error.
function _G.PrReviewNote() end

local note_file = vim.env.PR_REVIEW_NOTE
if not note_file or note_file == '' or vim.fn.filereadable(note_file) == 0 then
  return
end

local S = vim.diagnostic.severity
local severity = ({
  Critical = S.ERROR, Required = S.ERROR, Optional = S.WARN,
  Consider = S.INFO, Nit = S.HINT, FYI = S.HINT,
})[vim.env.PR_REVIEW_SEVERITY or ''] or S.WARN
local hl = ({ [S.ERROR] = 'DiagnosticError', [S.WARN] = 'DiagnosticWarn',
  [S.INFO] = 'DiagnosticInfo', [S.HINT] = 'DiagnosticHint' })[severity]

local raw = vim.fn.readfile(note_file)
local title = raw[1] or 'pr-review'
local body = vim.list_slice(raw, 2)

local ns = vim.api.nvim_create_namespace('pr_review')
-- Only this namespace: whatever the user's config does for other diagnostics stays as is.
vim.diagnostic.config({
  virtual_lines = true, virtual_text = false, underline = false, signs = true,
  severity_sort = true, update_in_insert = false,
}, ns)

-- Virtual lines don't wrap, so wrap the message to the window ourselves.
local function wrap(lines, width)
  local out = {}
  for _, l in ipairs(lines) do
    if l == '' then
      table.insert(out, '')
    else
      local cur = ''
      for word in l:gmatch('%S+') do
        if cur ~= '' and #cur + 1 + #word > width then
          table.insert(out, cur); cur = word
        else
          cur = cur == '' and word or (cur .. ' ' .. word)
        end
      end
      if cur ~= '' then table.insert(out, cur) end
    end
  end
  return out
end

local float_win
local function close_float()
  if float_win and vim.api.nvim_win_is_valid(float_win) then
    vim.api.nvim_win_close(float_win, true)
  end
  float_win = nil
end

local function open_float()
  close_float()
  local width = math.max(30, math.min(80, math.floor(vim.o.columns * 0.55)))
  local lines = wrap(body, width - 2)
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
  vim.bo[buf].filetype = 'markdown'
  float_win = vim.api.nvim_open_win(buf, false, {
    relative = 'editor', anchor = 'NE', row = 1, col = vim.o.columns - 1,
    width = width, height = math.min(#lines, vim.o.lines - 4),
    border = 'rounded', style = 'minimal', focusable = true, zindex = 50,
    title = ' ' .. title .. ' ', title_pos = 'left',
    footer = ' <leader>? toggle · Esc close · <leader>R full report ', footer_pos = 'right',
  })
  vim.wo[float_win].wrap = true
  vim.wo[float_win].winhighlight = 'FloatBorder:' .. hl .. ',FloatTitle:' .. hl
  for _, key in ipairs({ 'q', '<Esc>' }) do
    vim.keymap.set('n', key, close_float, { buffer = buf, nowait = true })
  end
end

local function toggle_float()
  if float_win and vim.api.nvim_win_is_valid(float_win) then close_float() else open_float() end
end

local function open_report()
  local report = vim.env.PR_REVIEW_REPORT
  if not report or report == '' or vim.fn.filereadable(report) == 0 then
    vim.notify('pr-review: no saved report for this branch', vim.log.levels.WARN)
    return
  end
  close_float()
  vim.cmd('tabnew ' .. vim.fn.fnameescape(report))
  vim.bo.readonly = true; vim.bo.modifiable = false
  vim.wo.wrap = true; vim.wo.linebreak = true
  -- Jump to this finding's line in the report.
  local loc = title:match('· ([^·]+)$')
  if loc then
    local file, line = loc:match('^%s*(.-):(%d+)')
    if file then vim.fn.search('\\V' .. vim.fn.escape(file .. ':' .. line, '\\')) end
  end
end

vim.api.nvim_create_user_command('Note', toggle_float, { desc = 'pr-review: toggle the finding note' })
vim.api.nvim_create_user_command('Review', open_report, { desc = 'pr-review: open the full report' })
vim.keymap.set('n', '<leader>?', toggle_float, { desc = 'pr-review: toggle the finding note' })
vim.keymap.set('n', '<leader>R', open_report, { desc = 'pr-review: open the full report' })
vim.keymap.set('n', '<Esc>', function()
  close_float()
  vim.cmd('nohlsearch')
end, { desc = 'pr-review: close the note' })

--- Put the note under `lines` (1-based) of the current buffer; open the float when asked.
-- Wrapped to the narrowest window showing the buffer, and re-wrapped on resize: the left pane
-- starts full width and only halves when tmux splits the diff pane in beside it.
local placed -- { buf, lines }
local function render()
  if not placed or not vim.api.nvim_buf_is_valid(placed.buf) then return end
  local width = math.huge
  for _, win in ipairs(vim.fn.win_findbuf(placed.buf)) do
    width = math.min(width, vim.api.nvim_win_get_width(win))
  end
  if width == math.huge then return end
  -- Leave room for the number/sign columns and the virtual line's connector.
  local message = table.concat(wrap(body, math.max(30, width - 16)), '\n')
  local diags = {}
  for _, l in ipairs(placed.lines) do
    table.insert(diags, { lnum = l - 1, col = 0, severity = severity, source = 'pr-review',
      message = message })
  end
  vim.diagnostic.set(ns, placed.buf, diags)
end

function _G.PrReviewNote(lines, show_float)
  placed = { buf = vim.api.nvim_get_current_buf(), lines = lines }
  render()
  if show_float then
    -- After startup has drawn the windows, so the float is placed against the final size.
    vim.schedule(open_float)
  end
end

vim.api.nvim_create_autocmd({ 'VimResized', 'WinResized' }, {
  callback = function()
    render()
    if float_win and vim.api.nvim_win_is_valid(float_win) then open_float() end
  end,
})
