-- nvim init for pr-review finding windows: the user's normal config, minus language servers,
-- plus the finding's note, live reloads, and (in the right pane) a refreshing branch diff.
--
-- Language servers are off because ruby-lsp in particular answers requests nvim has already
-- dropped, which surfaces as `LSP[ruby_lsp]: Error NO_RESULT_CALLBACK_FOUND` and a stall.
--
-- Environment (set by review-windows.sh):
--   PR_REVIEW_NOTE      note file: title line, then body
--   PR_REVIEW_SEVERITY  Critical | Required | Optional | Consider | Nit | FYI
--   PR_REVIEW_REPORT    the saved report, for <leader>R / :Review
--   PR_REVIEW_REPO, PR_REVIEW_MERGE_BASE, PR_REVIEW_PATH, PR_REVIEW_PAT
--                       right pane only: what to diff, and the flagged line's text to find
--
-- The left pane edits the real working file. Several windows may hold the same file, each in
-- its own nvim: unmodified buffers reload when another one saves (autoread + checktime), and
-- nvim's own "changed since reading" prompt guards a write over someone else's.
--
-- Keys, in either pane: <leader>? / :Note toggles the note box, <Esc> closes it,
-- <leader>R / :Review opens the full report in a tab. Right pane: :DiffRefresh (it also
-- refreshes whenever it gains focus).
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

-- Pick up saves made in the other windows' nvims.
vim.o.autoread = true
vim.api.nvim_create_autocmd({ 'FocusGained', 'BufEnter', 'CursorHold' }, {
  callback = function()
    if vim.fn.getcmdwintype() == '' and vim.bo.buftype == '' then vim.cmd('silent! checktime') end
  end,
})

-- Defined even without a note so the -c calls never error.
function _G.PrReviewNote() end
function _G.PrReviewDiffPane() end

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
local anchor_ns = vim.api.nvim_create_namespace('pr_review_anchor')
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

-- The note sits on extmarks, so it follows the flagged line through edits and reloads, and is
-- re-wrapped to the narrowest window showing the buffer whenever the layout changes (the left
-- pane starts full width and only halves when tmux splits the diff pane in beside it).
local placed -- { buf, marks = { extmark ids } }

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
  for _, id in ipairs(placed.marks) do
    local pos = vim.api.nvim_buf_get_extmark_by_id(placed.buf, anchor_ns, id, {})
    if pos[1] then
      table.insert(diags, { lnum = pos[1], col = 0, severity = severity, source = 'pr-review',
        message = message })
    end
  end
  vim.diagnostic.set(ns, placed.buf, diags)
end

local function place(buf, lines)
  vim.api.nvim_buf_clear_namespace(buf, anchor_ns, 0, -1)
  local count = vim.api.nvim_buf_line_count(buf)
  placed = { buf = buf, marks = {} }
  for _, l in ipairs(lines) do
    local row = math.min(math.max(l, 1), count) - 1
    table.insert(placed.marks, vim.api.nvim_buf_set_extmark(buf, anchor_ns, row, 0, {}))
  end
  render()
end

--- Put the note under `lines` (1-based) of the current buffer; open the float when asked.
function _G.PrReviewNote(lines, show_float)
  place(vim.api.nvim_get_current_buf(), lines)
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
vim.api.nvim_create_autocmd({ 'TextChanged', 'InsertLeave', 'BufReadPost', 'FileChangedShellPost' }, {
  callback = function(args)
    if placed and args.buf == placed.buf then render() end
  end,
})

--- Right pane: `git diff <merge-base> -- <path>` (branch + any uncommitted edits, so a fix
--- saved in the left pane shows up here), refreshed on focus, with the note on the change.
function _G.PrReviewDiffPane()
  local repo, mb, path = vim.env.PR_REVIEW_REPO, vim.env.PR_REVIEW_MERGE_BASE, vim.env.PR_REVIEW_PATH
  local pat = vim.trim(vim.env.PR_REVIEW_PAT or '')
  local buf = vim.api.nvim_get_current_buf()
  vim.bo[buf].buftype = 'nofile'; vim.bo[buf].bufhidden = 'hide'; vim.bo[buf].swapfile = false
  vim.api.nvim_buf_set_name(buf, 'diff: ' .. path)
  vim.bo[buf].filetype = 'diff'
  vim.wo.number = true; vim.wo.cursorline = true

  local function find_line()
    if pat == '' then return nil end
    local p = '\\V' .. vim.fn.escape(pat, '\\')
    local save = vim.api.nvim_win_get_cursor(0)
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    local row = vim.fn.search('^+\\s\\*' .. p, 'cW')
    if row == 0 then row = vim.fn.search(p, 'cW') end
    vim.api.nvim_win_set_cursor(0, save)
    return row > 0 and row or nil
  end

  local last
  local function refresh(first)
    local out = vim.fn.systemlist({ 'git', '-C', repo, 'diff', mb, '--', path })
    if vim.v.shell_error ~= 0 then out = { '# git diff failed: ' .. table.concat(out, ' ') } end
    if #out == 0 then
      out = { '# ' .. path .. ' is the same as at the branch point: either the finding is about',
        '# existing code, or your edits have undone what this branch changed here.' }
    end
    local text = table.concat(out, '\n')
    if text == last then return end
    last = text
    -- Keep the note's current row if the flagged text no longer matches (e.g. it was fixed).
    local keep = placed and placed.buf == buf and placed.marks[1]
      and vim.api.nvim_buf_get_extmark_by_id(buf, anchor_ns, placed.marks[1], {})[1]
    vim.bo[buf].modifiable = true
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, out)
    vim.bo[buf].modifiable = false
    vim.bo[buf].modified = false
    local row = find_line() or (keep and keep + 1) or 1
    place(buf, { row })
    if first then
      vim.api.nvim_win_set_cursor(0, { math.min(row, #out), 0 })
      vim.cmd('normal! zz')
    end
  end

  refresh(true)
  vim.api.nvim_create_user_command('DiffRefresh', function() refresh(false) end,
    { desc = 'pr-review: re-run the branch diff for this file' })
  vim.api.nvim_create_autocmd({ 'FocusGained', 'BufEnter' }, {
    buffer = buf, callback = function() refresh(false) end,
  })
end
