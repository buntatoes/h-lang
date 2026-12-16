-- Neovim integration for H (.hln): filetype detection, hl-lsp, hlfmt, and hlproj.
-- Drop into ~/.config/nvim/after/plugin/h.lua or require() from init.lua.

vim.filetype.add({
  extension = {
    hln = "h",
  },
})

local has_lsp_config = vim.lsp and type(vim.lsp.config) == "table" and type(vim.lsp.enable) == "function"

if has_lsp_config and vim.fn.executable("hl-lsp") == 1 then
  vim.lsp.config.hl_lsp = {
    cmd = { "hl-lsp" },
    filetypes = { "h" },
    root_markers = { "h.toml", ".git" },
  }
  vim.lsp.enable("hl_lsp")
end

vim.api.nvim_create_autocmd("FileType", {
  pattern = "h",
  callback = function(args)
    vim.bo[args.buf].commentstring = "# %s"
    vim.bo[args.buf].shiftwidth = 2
    vim.bo[args.buf].softtabstop = 2
    vim.bo[args.buf].tabstop = 2
    vim.bo[args.buf].expandtab = true

    if not has_lsp_config and vim.fn.executable("hl-lsp") == 1 then
      vim.lsp.start({
        name = "hl-lsp",
        cmd = { "hl-lsp" },
        root_dir = vim.fs.root(args.buf, { "h.toml", ".git" }) or vim.fn.getcwd(),
      })
    end
  end,
})

vim.api.nvim_create_user_command("HFormat", function()
  if vim.fn.executable("hlfmt") ~= 1 then
    vim.notify("hlfmt not found in PATH", vim.log.levels.ERROR)
    return
  end
  local path = vim.api.nvim_buf_get_name(0)
  if path == "" then
    return
  end
  local view = vim.fn.winsaveview()
  vim.cmd("write")
  local out = vim.fn.system({ "hlfmt", "--write", path })
  if vim.v.shell_error ~= 0 then
    vim.notify("hlfmt failed: " .. out, vim.log.levels.ERROR)
    return
  end
  vim.cmd("edit!")
  vim.fn.winrestview(view)
end, {})

local proj_view_modes = { "outline", "tree", "table", "source", "json" }
vim.g.h_nvim_proj_loaded = 1
local proj_wrap_ops = {
  ["if"] = "wrap_if",
  ["while"] = "wrap_while",
  ["arena"] = "wrap_arena",
  ["match"] = "wrap_match",
}

local function get_hl_lsp_client(bufnr)
  local get_clients = vim.lsp and (vim.lsp.get_clients or vim.lsp.get_active_clients)
  if not get_clients then
    return nil
  end
  local clients = get_clients({ bufnr = bufnr })
  for _, client in ipairs(clients) do
    if client.name == "hl_lsp" or client.name == "hl-lsp" then
      return client
    end
  end
  return nil
end

local function lsp_request(client, method, params, handler, bufnr)
  if vim.fn.has("nvim-0.11") == 1 then
    return client:request(method, params, handler, bufnr)
  end
  return client.request(method, params, handler, bufnr)
end

local function decode_json(raw)
  local ok, decoded = pcall(function()
    if vim.json and vim.json.decode then
      return vim.json.decode(raw)
    end
    return vim.fn.json_decode(raw)
  end)
  if ok then
    return decoded
  end
  return nil
end

local function open_proj_scratch(mode, content)
  local lines = vim.split(content or "", "\n", { plain = true })
  if #lines > 1 and lines[#lines] == "" then
    table.remove(lines, #lines)
  end
  local title = "HProj://" .. mode
  local target_win = nil
  local target_buf = nil
  for _, win in ipairs(vim.api.nvim_list_wins()) do
    local b = vim.api.nvim_win_get_buf(win)
    if vim.api.nvim_buf_get_name(b) == title then
      target_win = win
      target_buf = b
      break
    end
  end
  if not target_win then
    vim.cmd("botright vnew")
    target_win = vim.api.nvim_get_current_win()
    target_buf = vim.api.nvim_get_current_buf()
    pcall(vim.api.nvim_buf_set_name, target_buf, title)
    vim.bo[target_buf].buftype = "nofile"
    vim.bo[target_buf].bufhidden = "wipe"
    vim.bo[target_buf].swapfile = false
    vim.keymap.set("n", "q", "<Cmd>close<CR>", { buffer = target_buf, silent = true, nowait = true })
  else
    vim.api.nvim_set_current_win(target_win)
  end
  vim.bo[target_buf].modifiable = true
  vim.bo[target_buf].readonly = false
  vim.api.nvim_buf_set_lines(target_buf, 0, -1, false, lines)
  vim.bo[target_buf].modifiable = false
  vim.bo[target_buf].readonly = true
  if mode == "source" then
    vim.bo[target_buf].filetype = "h"
  elseif mode == "json" then
    vim.bo[target_buf].filetype = "json"
  else
    vim.bo[target_buf].filetype = "text"
  end
end

local function find_node_at_pos(tree, line1, col1)
  local best_exact = nil
  local best_exact_lines = math.huge
  local best_exact_cols = math.huge
  local best_line = nil
  local best_line_span = math.huge

  local function visit(node)
    if type(node) ~= "table" then
      return
    end
    if type(node.id) == "number" and type(node.line) == "number" then
      local sl = node.line
      local sc = node.col or 1
      local el = node.end_line or sl
      local ec = node.end_col or sc
      local after_start = (line1 > sl) or (line1 == sl and col1 >= sc)
      local before_end = (line1 < el) or (line1 == el and col1 <= ec)
      local line_span = el - sl
      local col_span = (el == sl) and math.max(0, ec - sc) or 100000
      if after_start and before_end then
        if line_span < best_exact_lines
          or (line_span == best_exact_lines and col_span < best_exact_cols)
          or (line_span == best_exact_lines and col_span == best_exact_cols and node.id > (best_exact or -1))
        then
          best_exact = node.id
          best_exact_lines = line_span
          best_exact_cols = col_span
        end
      elseif line1 >= sl and line1 <= el then
        if line_span < best_line_span
          or (line_span == best_line_span and node.id > (best_line or -1))
        then
          best_line = node.id
          best_line_span = line_span
        end
      end
    end
    if type(node.root) == "table" then
      visit(node.root)
    end
    if type(node.nodes) == "table" then
      for _, child in ipairs(node.nodes) do
        visit(child)
      end
    end
    if type(node.children) == "table" then
      for _, child in ipairs(node.children) do
        visit(child)
      end
    end
    if node[1] ~= nil then
      for _, child in ipairs(node) do
        visit(child)
      end
    end
  end

  visit(tree)
  return best_exact or best_line
end

local function resolve_node_for_op(tree, line1, col1, op)
  local by_id = {}
  local function index_nodes(node)
    if type(node) ~= "table" then
      return
    end
    if type(node.id) == "number" then
      by_id[node.id] = node
    end
    if type(node.root) == "table" then
      index_nodes(node.root)
    end
    if type(node.nodes) == "table" then
      for _, child in ipairs(node.nodes) do
        index_nodes(child)
      end
    end
    if type(node.children) == "table" then
      for _, child in ipairs(node.children) do
        if type(child) == "table" then
          index_nodes(child)
        end
      end
    end
    if node[1] ~= nil then
      for _, child in ipairs(node) do
        if type(child) == "table" then
          index_nodes(child)
        end
      end
    end
  end
  index_nodes(tree)

  local nid = find_node_at_pos(tree, line1, col1)
  if not nid then
    return nil
  end
  local cur = by_id[nid]
  if not cur then
    return nid
  end

  local function is_stmt_kind(k)
    return type(k) == "string" and vim.startswith(k, "stmt_")
  end
  local function is_unwrappable_kind(k)
    return k == "stmt_if"
      or k == "stmt_while"
      or k == "stmt_for"
      or k == "stmt_with_arena"
      or k == "expr_match"
      or k == "expr_unary"
      or k == "expr_try"
      or k == "expr_deref"
  end

  local steps = 0
  if op == "wrap_if" or op == "wrap_while" or op == "wrap_arena" then
    while cur and steps < 64 do
      if is_stmt_kind(cur.kind) then
        return cur.id
      end
      if not cur.parent_id or cur.parent_id <= 0 then
        break
      end
      cur = by_id[cur.parent_id]
      steps = steps + 1
    end
  elseif op == "wrap_match" then
    while cur and steps < 64 do
      if is_stmt_kind(cur.kind) or (type(cur.kind) == "string" and vim.startswith(cur.kind, "expr_")) then
        return cur.id
      end
      if not cur.parent_id or cur.parent_id <= 0 then
        break
      end
      cur = by_id[cur.parent_id]
      steps = steps + 1
    end
  elseif op == "unwrap" then
    while cur and steps < 64 do
      if is_unwrappable_kind(cur.kind) then
        return cur.id
      end
      if not cur.parent_id or cur.parent_id <= 0 then
        break
      end
      cur = by_id[cur.parent_id]
      steps = steps + 1
    end
  end
  return nid
end

local function jump_to_next_hole(win, holes)
  if type(holes) ~= "table" or #holes == 0 then
    vim.notify("No projectional holes in buffer", vim.log.levels.INFO)
    return
  end
  local items = {}
  for _, h in ipairs(holes) do
    local line1 = h.line or 1
    local col0 = math.max(0, (h.col or 1) - 1)
    if type(h.range) == "table" and type(h.range.start) == "table" then
      line1 = (h.range.start.line or 0) + 1
      col0 = h.range.start.character or 0
    end
    table.insert(items, {
      id = h.id or 0,
      sort = h.hole_sort or h.sort or "expr",
      line1 = line1,
      col0 = col0,
    })
  end
  table.sort(items, function(a, b)
    if a.line1 ~= b.line1 then
      return a.line1 < b.line1
    end
    return a.col0 < b.col0
  end)

  if not vim.api.nvim_win_is_valid(win) then
    return
  end
  local pos = vim.api.nvim_win_get_cursor(win)
  local cur_line1 = pos[1]
  local cur_col0 = pos[2]
  local target = items[1]
  for _, item in ipairs(items) do
    if item.line1 > cur_line1 or (item.line1 == cur_line1 and item.col0 > cur_col0) then
      target = item
      break
    end
  end
  local bufnr = vim.api.nvim_win_get_buf(win)
  local max_line = math.max(1, vim.api.nvim_buf_line_count(bufnr))
  local safe_line = math.min(math.max(1, target.line1), max_line)
  local line_text = vim.api.nvim_buf_get_lines(bufnr, safe_line - 1, safe_line, false)[1] or ""
  local safe_col = math.min(math.max(0, target.col0), #line_text)
  vim.api.nvim_win_set_cursor(win, { safe_line, safe_col })
  vim.notify(string.format("Projectional hole #%d (%s)", target.id, target.sort), vim.log.levels.INFO)
end

local function apply_proj_op_cli(op, arg)
  if vim.fn.executable("hlproj") ~= 1 then
    vim.notify("hlproj not found in PATH", vim.log.levels.ERROR)
    return
  end
  local path = vim.api.nvim_buf_get_name(0)
  if path == "" then
    vim.notify("Save buffer to a file before running projectional commands", vim.log.levels.WARN)
    return
  end
  local view = vim.fn.winsaveview()
  local pos = vim.api.nvim_win_get_cursor(0)
  local line1 = pos[1]
  local col1 = pos[2] + 1
  vim.cmd("write")

  local tree_raw = vim.fn.system({ "hlproj", "view", "--mode", "json", path })
  if vim.v.shell_error ~= 0 then
    vim.notify("hlproj view failed: " .. vim.trim(tree_raw), vim.log.levels.ERROR)
    return
  end
  local tree = decode_json(tree_raw)
  local nid = resolve_node_for_op(tree, line1, col1, op)
  if not nid then
    vim.notify("No projectional node found at cursor", vim.log.levels.WARN)
    return
  end

  local cmd = { "hlproj", "apply", "--op", op, "--node", tostring(nid), "--in-place" }
  if arg and arg ~= "" then
    table.insert(cmd, "--arg")
    table.insert(cmd, arg)
  end
  table.insert(cmd, path)
  local out = vim.fn.system(cmd)
  if vim.v.shell_error ~= 0 then
    vim.notify("hlproj apply failed: " .. vim.trim(out), vim.log.levels.ERROR)
    return
  end
  vim.cmd("edit!")
  vim.fn.winrestview(view)
end

local function apply_proj_op(op, arg)
  local bufnr = vim.api.nvim_get_current_buf()
  local win = vim.api.nvim_get_current_win()
  local client = get_hl_lsp_client(bufnr)
  if client then
    local uri = vim.uri_from_bufnr(bufnr)
    local pos = vim.api.nvim_win_get_cursor(win)
    local line1 = pos[1]
    local col1 = pos[2] + 1
    lsp_request(client, "h/projectionalTree", {
      textDocument = { uri = uri },
    }, function(tree_err, tree_res)
      if tree_err or not tree_res then
        vim.schedule(function()
          vim.notify("h/projectionalTree failed", vim.log.levels.ERROR)
        end)
        return
      end
      local nid = resolve_node_for_op(tree_res, line1, col1, op)
      if not nid then
        vim.schedule(function()
          vim.notify("No projectional node found at cursor", vim.log.levels.WARN)
        end)
        return
      end
      lsp_request(client, "h/projectionalEdit", {
        textDocument = { uri = uri },
        op = op,
        nodeId = nid,
        arg = arg or "",
      }, function(edit_err, edit_res)
        vim.schedule(function()
          if edit_err or not edit_res then
            vim.notify("h/projectionalEdit failed", vim.log.levels.ERROR)
            return
          end
          if not edit_res.ok then
            vim.notify("Projectional edit failed: " .. tostring(edit_res.message or "error"), vim.log.levels.WARN)
            return
          end
          if edit_res.edit and edit_res.edit ~= vim.NIL then
            vim.lsp.util.apply_workspace_edit(edit_res.edit, client.offset_encoding or "utf-16")
          end
        end)
      end, bufnr)
    end, bufnr)
    return
  end
  apply_proj_op_cli(op, arg)
end

vim.api.nvim_create_user_command("HProjView", function(opts)
  local mode = (opts.args and opts.args ~= "") and opts.args or "outline"
  local bufnr = vim.api.nvim_get_current_buf()
  local client = get_hl_lsp_client(bufnr)
  if client then
    local uri = vim.uri_from_bufnr(bufnr)
    lsp_request(client, "h/projectionalView", {
      textDocument = { uri = uri },
      mode = mode,
      showIds = true,
    }, function(err, res)
      vim.schedule(function()
        if err or not res or not res.content then
          vim.notify("h/projectionalView failed", vim.log.levels.ERROR)
          return
        end
        open_proj_scratch(mode, res.content)
      end)
    end, bufnr)
    return
  end

  if vim.fn.executable("hlproj") ~= 1 then
    vim.notify("Neither hl-lsp nor hlproj is available", vim.log.levels.ERROR)
    return
  end
  local path = vim.api.nvim_buf_get_name(bufnr)
  if path == "" then
    vim.notify("Save buffer to a file before running :HProjView without hl-lsp", vim.log.levels.WARN)
    return
  end
  if vim.bo[bufnr].modified then
    vim.cmd("write")
  end
  local out = vim.fn.system({ "hlproj", "view", "--mode", mode, "--ids", path })
  if vim.v.shell_error ~= 0 then
    vim.notify("hlproj view failed: " .. vim.trim(out), vim.log.levels.ERROR)
    return
  end
  open_proj_scratch(mode, out)
end, {
  nargs = "?",
  complete = function(arg_lead)
    return vim.tbl_filter(function(m)
      return vim.startswith(m, arg_lead)
    end, proj_view_modes)
  end,
})

vim.api.nvim_create_user_command("HProjEdit", function()
  if vim.fn.executable("hlproj") ~= 1 then
    vim.notify("hlproj not found in PATH", vim.log.levels.ERROR)
    return
  end
  local src_buf = vim.api.nvim_get_current_buf()
  local src_win = vim.api.nvim_get_current_win()
  local path = vim.api.nvim_buf_get_name(src_buf)
  if path == "" then
    vim.notify("Save buffer to a file before running :HProjEdit", vim.log.levels.WARN)
    return
  end
  local view = vim.fn.winsaveview()
  vim.cmd("write")

  vim.cmd("botright split")
  vim.cmd("enew")
  local term_win = vim.api.nvim_get_current_win()
  local term_buf = vim.api.nvim_get_current_buf()
  vim.bo[term_buf].bufhidden = "wipe"

  local job_opts = {
    on_exit = function(_, code)
      vim.schedule(function()
        if code == 0 and vim.api.nvim_win_is_valid(term_win) then
          pcall(vim.api.nvim_win_close, term_win, true)
        end
        if vim.api.nvim_win_is_valid(src_win) and vim.api.nvim_buf_is_valid(src_buf) then
          vim.api.nvim_set_current_win(src_win)
          if vim.api.nvim_win_get_buf(src_win) == src_buf then
            vim.cmd("edit!")
            vim.fn.winrestview(view)
          end
        end
      end)
    end,
  }
  if vim.fn.has("nvim-0.11") == 1 then
    vim.fn.jobstart({ "hlproj", "edit", path }, vim.tbl_extend("force", job_opts, { term = true }))
  else
    vim.fn.termopen({ "hlproj", "edit", path }, job_opts)
  end
  vim.cmd("startinsert")
end, {})

vim.api.nvim_create_user_command("HProjWrap", function(opts)
  local kind = vim.trim(opts.args or "")
  local op = proj_wrap_ops[kind]
  if not op then
    vim.notify("Usage: :HProjWrap <if|while|arena|match>", vim.log.levels.ERROR)
    return
  end
  apply_proj_op(op, "")
end, {
  nargs = 1,
  complete = function(arg_lead)
    local kinds = { "if", "while", "arena", "match" }
    return vim.tbl_filter(function(k)
      return vim.startswith(k, arg_lead)
    end, kinds)
  end,
})

vim.api.nvim_create_user_command("HProjUnwrap", function()
  apply_proj_op("unwrap", "")
end, {})

vim.api.nvim_create_user_command("HProjNextHole", function()
  local bufnr = vim.api.nvim_get_current_buf()
  local win = vim.api.nvim_get_current_win()
  local client = get_hl_lsp_client(bufnr)
  if client then
    local uri = vim.uri_from_bufnr(bufnr)
    lsp_request(client, "h/projectionalHoles", {
      textDocument = { uri = uri },
    }, function(err, res)
      vim.schedule(function()
        if err then
          vim.notify("h/projectionalHoles failed", vim.log.levels.ERROR)
          return
        end
        jump_to_next_hole(win, res or {})
      end)
    end, bufnr)
    return
  end

  if vim.fn.executable("hlproj") ~= 1 then
    vim.notify("Neither hl-lsp nor hlproj is available", vim.log.levels.ERROR)
    return
  end
  local path = vim.api.nvim_buf_get_name(bufnr)
  if path == "" then
    vim.notify("Save buffer to a file before running :HProjNextHole without hl-lsp", vim.log.levels.WARN)
    return
  end
  if vim.bo[bufnr].modified then
    vim.cmd("write")
  end
  local raw = vim.fn.system({ "hlproj", "view", "--mode", "json", "--holes", path })
  if vim.v.shell_error ~= 0 then
    vim.notify("hlproj view --holes failed: " .. vim.trim(raw), vim.log.levels.ERROR)
    return
  end
  local holes = decode_json(raw) or {}
  jump_to_next_hole(win, holes)
end, {})
