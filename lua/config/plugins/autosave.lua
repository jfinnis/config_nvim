--
-- autosave settings
--

return {
    'pocco81/auto-save.nvim',
    config = function()
        require('auto-save').setup {
            execution_message = {
                message = function ()
                    return ''
                end
            }
        }

        -- toggle autosave
        vim.api.nvim_set_keymap('n', '<leader>S', ':ASToggle<CR>',
            { desc = '[;] Toggle Auto[S]ave', silent = true })
    end
}
