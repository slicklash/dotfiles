function! dein#types#git_nosub#define() abort
  return s:type
endfunction

let s:git = dein#types#git#define()
let s:type = s:git->copy()
let s:type.name = 'git_nosub'

function! s:type.init(repo, options) abort
  let plugin = s:git.init(a:repo, a:options)
  if !plugin->empty()
    let plugin.type = self.name
  endif
  return plugin
endfunction

function! s:type.get_sync_command(plugin) abort
  let cmd = s:git.get_sync_command(a:plugin)
  if cmd->type() == v:t_list
    return cmd->filter({ _, val -> val !=# '--recursive' })
  endif
  return cmd->substitute('\%( && \|; and \|; if (\$?) { \)\V'
        \ .. escape(self.command, '\')
        \ .. ' submodule update --init --recursive\m\%( }\)\=$', '', '')
endfunction
