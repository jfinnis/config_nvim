--
-- oil - file explorer
--

-- for toggling file detail view
local detail = false

-- Declare a global function to retrieve the current directory
function _G.get_oil_winbar()
    local dir = require('oil').get_current_dir()
    if dir then
        return vim.fn.fnamemodify(dir, ':~')
    else
        -- If there is no current directory (e.g. over ssh), just show the buffer name
        return vim.api.nvim_buf_get_name(0)
    end
end

return {
    'stevearc/oil.nvim',
    dependencies = { 'nvim-tree/nvim-web-devicons' },
    opts = {},
    lazy = false,
    config = function()
        require('oil').setup({
            columns = { 'icon' },
            keymaps = {
                ['<leader><esc>'] = { 'actions.close', mode = 'n' },
                ['gd'] = {
                    desc = 'Toggle file detail view',
                    callback = function()
                        detail = not detail
                        if detail then
                            require('oil').set_columns({ 'icon', 'permissions', 'size', 'mtime' })
                        else
                            require('oil').set_columns({ 'icon' })
                        end
                    end,
                },
            },
            view_options = {
                show_hidden = true,
            },
            -- This function defines what will never be shown, even when `show_hidden` is set
            is_always_hidden = function(name, bufnr)
                return false
            end,
            -- Customize the highlight group for the file name
            highlight_filename = function(entry, is_hidden, is_link_target, is_link_orphan)
                return nil
            end,
            git = {
                -- Return true to automatically git add/mv/rm files
                add = function(path)
                    return false
                end,
                mv = function(src_path, dest_path)
                    return true
                end,
                rm = function(path)
                    return true
                end,
            },
            preview_win = {
                -- A function that returns true to disable preview on a file e.g. to avoid lag
                -- TODO: this is not working?
                disable_preview = function(filename)
                    return filename == 'package-lock.json'
                        or filename == 'mthesaur.txt'
                end,
            },
        })

        vim.keymap.set('n', '-', ':Oil<cr>', { desc = '[-] Open parent directory', silent = true })

        -- A floating panel shows the preview above the editor without taking
        -- focus, unlike qlmanage which always activates its app and pulls the
        -- keyboard out of nvim.
        local panel_src = vim.fs.joinpath(vim.fn.stdpath('config'), 'bin', 'qpreview-panel.swift')
        local panel_bin = vim.fs.joinpath(vim.fn.stdpath('cache'), 'qpreview-panel')

        local panel_built = function()
            local src = vim.uv.fs_stat(panel_src)
            local bin = vim.uv.fs_stat(panel_bin)
            if src and bin and bin.mtime.sec >= src.mtime.sec then
                return true
            end
            if not src or vim.fn.executable('swiftc') == 0 then
                vim.notify('swiftc/panel source missing, falling back to qlmanage', vim.log.levels.WARN)
                return false
            end
            vim.notify('Building preview panel helper (once)', vim.log.levels.INFO)
            local result =
                vim.system({ 'swiftc', '-O', panel_src, '-o', panel_bin }, { text = true }):wait()
            if result.code ~= 0 then
                vim.notify('Panel build failed:\n' .. (result.stderr or ''), vim.log.levels.ERROR)
                return false
            end
            return true
        end

        -- fallback path when the panel can't be built
        local ql_activate = function()
            vim.defer_fn(function()
                vim.system({
                    'osascript',
                    '-e',
                    'tell application id "com.apple.quicklook.qlmanage" to activate',
                }, { timeout = 5000 })
            end, 100)
        end

        local ql_show = function(path, cleanup)
            vim.system({ 'qlmanage', '-p', path }, {}, function(result)
                if cleanup then
                    vim.uv.fs_unlink(cleanup)
                end
                if result.code ~= 0 then
                    vim.notify("'qlmanage -p' failed with code: " .. result.code, vim.log.levels.ERROR)
                    vim.notify('Stderr:\n' .. result.stderr, vim.log.levels.ERROR)
                end
            end)
            ql_activate()
        end

        local panel
        local panel_ok = false
        local panel_path

        local close_panel = function()
            if panel then
                panel:kill(15)
                panel = nil
            end
        end

        local dismiss = function()
            close_panel()
            panel_path = nil
        end

        -- `cleanup` is a throwaway file to delete once the preview is closed
        local show = function(path, cleanup)
            close_panel()
            if not panel_ok then
                return ql_show(path, cleanup)
            end
            panel = vim.system({ panel_bin, path }, {}, function()
                -- on_exit runs in a fast event context, where vim.fn isn't allowed
                if cleanup then
                    vim.uv.fs_unlink(cleanup)
                end
            end)
        end

        -- mac quicklook option for oil buffers
        local qpreview = function()
            -- build here, in a normal context: the SVG path calls show() from a
            -- vim.system callback, where blocking wait() is not allowed
            panel_ok = panel_built()

            local oil = require('oil')
            local entry = oil.get_cursor_entry()
            if not entry then
                return vim.notify('Could not find entry under cursor', vim.log.levels.WARN)
            end
            local url = vim.api.nvim_buf_get_name(0) .. entry.name
            local path = string.gsub(url, "oil://", "")
            if path == nil then
                return vim.notify('Cursor is not on valid entry')
            end

            -- same entry again dismisses the preview
            if panel and panel_path == path then
                return dismiss()
            end
            panel_path = path

            if not path:lower():match('%.svgz?$') then
                return show(path)
            end

            -- Quick Look's SVG generator draws the artwork at its intrinsic size
            -- in the corner of a large empty window (a 30px icon stays 30px), so
            -- rasterise it at 2x on a canvas with a margin.
            local rsvg = vim.fn.exepath('rsvg-convert')
            if rsvg == '' then
                vim.notify('rsvg-convert not found, previewing SVG as-is', vim.log.levels.WARN)
                return show(path)
            end

            local png = vim.fn.tempname() .. '.png'
            vim.system({
                rsvg,
                '--keep-aspect-ratio',
                '--width', '896',
                '--height', '896',
                '--page-width', '1024',
                '--page-height', '1024',
                '--left', '64',
                '--top', '64',
                path,
                '--output', png,
            }, { text = true }, function(result)
                if result.code ~= 0 then
                    return vim.notify(
                        'rsvg-convert failed:\n' .. (result.stderr or ''),
                        vim.log.levels.ERROR
                    )
                end
                show(png, png)
            end)
        end

        vim.api.nvim_create_autocmd('User', {
            pattern = 'OilEnter',
            callback = function(args)
                local b = args.data.buf
                vim.keymap.set('n', 'g<leader>', qpreview, { buffer = b, desc = 'Quick Preview' })
                vim.api.nvim_create_autocmd('BufLeave', { buffer = b, callback = dismiss })
            end,
        })

        vim.api.nvim_create_autocmd('VimLeavePre', { callback = dismiss })
    end,
}
