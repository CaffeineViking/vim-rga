" Description: View the AMD ISA of a shader with the Radeon GPU Analyzer.
" Maintainer: Erik S. V. Jansson <caffeineviking@gmail.com>

let s:defaults = {
    \ 'path': 'rga', 'asic': 'gfx1100', 'model': '6_0', 'entry': 'main',
    \ 'offline': 1, 'args': [], 'defines': [], 'include_paths': [],
    \ 'auto': 0, 'split': 'vertical rightbelow', 'quickfix': 1,
    \ 'comments': 0, 'filetype': 'rdna' }

" Stages are named as in HLSL, and GLSL (and RGA) names are aliases of them.
let s:glsl_flags = {
    \ 'vs': 'vert', 'hs': 'tesc', 'ds': 'tese', 'gs': 'geom',
    \ 'ps': 'frag', 'cs': 'comp', 'ms': 'mesh', 'as': 'task' }
let s:aliases = {
    \ 'vertex': 'vs', 'hull': 'hs', 'domain': 'ds', 'geometry': 'gs',
    \ 'pixel': 'ps', 'fragment': 'ps', 'compute': 'cs', 'amplification': 'as' }
for [s:hlsl, s:glsl] in items(s:glsl_flags)
    let s:aliases[s:hlsl] = s:hlsl
    let s:aliases[s:glsl] = s:hlsl
endfor

let s:asics = ['gfx1100', 'gfx1101', 'gfx1102', 'gfx1103', 'gfx1150',
    \ 'gfx1151', 'gfx1152', 'gfx1153', 'gfx1200', 'gfx1201']

let s:names = {'isa': 'rga://isa', 'before': 'rga://before'}

" What is shown now, and what has been compiled for each shader, entry point
" and GPU: the current result, the one before it, and optionally a pinned one.
let s:view = {}
let s:history = {}
let s:run = {}
let s:log = []
let s:writing = 0

" Settings can be given per buffer (b:rga_*) or globally (g:rga_*).
function! s:Option(name) abort
    return get(b:, 'rga_' . a:name, get(g:, 'rga_' . a:name, s:defaults[a:name]))
endfunction

function! s:Error(message) abort
    redraw
    echohl ErrorMsg | echomsg 'RGA: ' . a:message | echohl None
endfunction

" Commands: {
    function! rga#Compile(...) abort
        try
            call s:Start(rga#Resolve(a:000))
        catch /^RGA: /
            call s:Error(v:exception[5:])
        endtry
    endfunction

    function! rga#Replay() abort
        if !exists('b:rga_last')
            return rga#Compile()
        endif
        try
            call s:Start(b:rga_last)
        catch /^RGA: /
            call s:Error(v:exception[5:])
        endtry
    endfunction

    function! rga#ToggleAuto() abort
        let b:rga_auto = !s:Option('auto')
        echo 'RGA: compile on save is ' . (b:rga_auto ? 'on' : 'off')
        if b:rga_auto
            call rga#Replay()
        endif
    endfunction

    " Only shaders that have been compiled once are recompiled when saved.
    function! rga#OnWrite() abort
        if !s:writing && exists('b:rga_last') && s:Option('auto')
            call rga#Replay()
        endif
    endfunction

    function! rga#ShowLog() abort
        if empty(s:log)
            return s:Error('nothing has been compiled yet')
        endif
        botright new
        setlocal buftype=nofile bufhidden=wipe noswapfile nobuflisted
        call setline(1, s:log)
        setlocal nomodifiable
    endfunction

    " Later results are compared with the pinned one, instead of the one before.
    function! rga#Pin(unpin) abort
        if empty(s:view)
            return s:Error('nothing has been compiled yet')
        endif
        let history = s:history[s:view.key]
        if a:unpin
            silent! unlet history.pinned
        else
            let history.pinned = history.current
        endif
        call s:Render()
        echo 'RGA: ' . (a:unpin ? 'unpinned ' : 'pinned ') . s:view.title
    endfunction

    function! rga#ToggleDiff() abort
        if empty(s:view)
            return s:Error('nothing has been compiled yet')
        endif
        let window = win_getid()
        let before = bufwinid(s:names.before)
        if before >= 0
            call win_gotoid(before)
            diffoff
            close
            if win_gotoid(bufwinid(s:names.isa))
                diffoff
                setlocal nowrap nofoldenable
            endif
        elseif empty(s:Baseline())
            return s:Error('nothing to compare with yet, change the shader or use :RgaPin')
        else
            call s:ShowWindow('isa', window, s:view.split)
            call s:ShowWindow('before', bufwinid(s:names.isa), 'vertical leftabove')
            call s:Render()
            for name in ['before', 'isa']
                call win_gotoid(bufwinid(s:names[name]))
                diffthis
            endfor
        endif
        call win_gotoid(window)
    endfunction

    function! rga#Complete(lead, line, position) abort
        if a:lead =~# '^-asic='
            let candidates = map(copy(s:asics), '"-asic=" . v:val')
        elseif a:lead =~# '^-stage='
            let candidates = map(sort(keys(s:glsl_flags)), '"-stage=" . v:val')
        elseif a:lead =~# '^-'
            let candidates = ['-asic=', '-stage=', '-model=']
        else
            let candidates = s:Language() ==# 'hlsl' ?
                \ map(rga#Functions(getline(1, '$')), 'v:val.name') : []
        endif
        return filter(candidates, 'stridx(v:val, a:lead) == 0')
    endfunction
" }

" Detection: {
    function! s:Language() abort
        let extension = tolower(expand('%:e'))
        if &filetype ==# 'glsl' || extension ==# 'glsl' ||
            \ index(values(s:glsl_flags), extension) >= 0
            return 'glsl'
        elseif &filetype ==# 'hlsl' ||
            \ extension =~# '^\%(hlsl\|hlsli\|fx\|fxh\|usf\|ush\)$'
            return 'hlsl'
        endif
        return ''
    endfunction

    " Removes comments, and delimiters inside strings, but keeps all newlines.
    function! s:Blank(text) abort
        if a:text[0] ==# '"'
            return substitute(a:text, '[{};]', ' ', 'g')
        endif
        return ' ' . repeat("\n", count(a:text, "\n"))
    endfunction

    " Finds HLSL function definitions, and the stage of those that look like an
    " entry point. This isn't a real parser, but is enough for most shaders.
    function! rga#Functions(lines) abort
        let lines = []
        let directive = 0
        for line in a:lines
            let directive = directive || line =~# '^\s*#'
            call add(lines, directive ? '' : line)
            let directive = directive && line =~# '\\$'
        endfor
        let text = substitute(join(lines, "\n"),
            \ '//[^\n]*\|/\*\_.\{-}\*/\|"[^"\n]*"', '\=s:Blank(submatch(0))', 'g')

        let functions = []
        let current = {}
        let depth = 0
        let lnum = 1
        for piece in split(text, '[{};]\zs')
            let first = lnum + count(matchstr(piece, '^\_s*'), "\n")
            let lnum += count(piece, "\n")
            if depth > 0 && !empty(current)
                let current.body .= piece
            endif
            if piece[-1:] ==# '{'
                let header = substitute(piece[:-2], '\_s\+', ' ', 'g')
                if header =~# '^ \?namespace\>'
                    continue
                elseif depth == 0
                    let current = s:ParseHeader(header)
                    let current.first = first
                endif
                let depth += 1
            elseif piece[-1:] ==# '}'
                let depth = max([depth - 1, 0])
                if depth == 0 && has_key(current, 'name')
                    let current.last = lnum
                    let current.stage = s:FunctionStage(current)
                    call add(functions, current)
                endif
                if depth == 0
                    let current = {}
                endif
            endif
        endfor
        return functions
    endfunction

    function! s:ParseHeader(header) abort
        let attributes = matchstr(a:header, '^ \?\%(\[[^]]*\] \?\)*')
        let match = matchlist(a:header[len(attributes):],
            \ '^[^()=:]*[[:alnum:]_>] \(\h\w*\) \?(.*) \?\%(: \?\(\w\+\)\)\? \?$')
        let result = {'body': '', 'attributes': attributes}
        if !empty(match)
            let result.name = match[1]
            let result.semantic = match[2]
        endif
        return result
    endfunction

    function! s:FunctionStage(function) abort
        let attributes = tolower(a:function.attributes)
        let shader = matchstr(attributes, '\<shader \?( \?"\zs\w\+')
        if has_key(s:aliases, shader)
            return s:aliases[shader]
        elseif attributes =~# '\<numthreads\>'
            return attributes =~# '\<outputtopology\>' ? 'ms' :
                \ a:function.body =~# '\<DispatchMesh\>' ? 'as' : 'cs'
        elseif attributes =~# '\<\%(outputcontrolpoints\|patchconstantfunc\)\>'
            return 'hs'
        elseif attributes =~# '\<domain\>'
            return 'ds'
        elseif attributes =~# '\<maxvertexcount\>'
            return 'gs'
        elseif attributes =~# '\<earlydepthstencil\>'
            return 'ps'
        endif

        let stage = s:NameStage(a:function.name)
        if !empty(stage)
            return stage
        elseif a:function.semantic =~? '^SV_\%(Target\|Depth\)'
            return 'ps'
        elseif a:function.semantic ==? 'SV_Position'
            return 'vs'
        endif
        return ''
    endfunction

    " Names such as CSMain, cs_main, MainCS and main_cs.
    function! s:NameStage(name) abort
        let stage = matchstr(a:name, '\C^\%([VHDGPCMA]S\ze\%([A-Z_]\|[Mm]ain\|$\)' .
            \ '\|[vhdgpcma]s\ze\%(_\|[Mm]ain\|$\)\)')
        if empty(stage)
            let stage = matchstr(a:name, '\C\%([a-z0-9_]\zs[VHDGPCMA]S\|_\zs[vhdgpcma]s\)$')
        endif
        return tolower(stage)
    endfunction

    " Names such as blur.cs.hlsl, blur_cs.hlsl, BlurCS.hlsl and blur.comp.glsl.
    function! s:FileStage() abort
        for part in reverse(split(expand('%:t'), '\.')[1:])
            if has_key(s:aliases, tolower(part))
                return s:aliases[tolower(part)]
            endif
        endfor
        return s:NameStage(expand('%:t:r'))
    endfunction

    " Turns the arguments of :Rga into everything needed to compile the buffer.
    function! rga#Resolve(arguments) abort
        let given = {'args': []}
        let index = 0
        while index < len(a:arguments)
            let argument = a:arguments[index]
            let option = matchlist(argument, '^-\(asic\|stage\|model\)=\(.\+\)$')
            if argument ==# '--'
                let given.args = a:arguments[index + 1:]
                break
            elseif !empty(option)
                let given[option[1]] = option[2]
            elseif argument =~# '^-' || has_key(given, 'entry')
                throw 'RGA: unexpected argument ' . argument
            else
                let given.entry = argument
            endif
            let index += 1
        endwhile

        if has_key(given, 'stage')
            if !has_key(s:aliases, tolower(given.stage))
                throw 'RGA: unknown stage ' . given.stage
            endif
            let given.stage = s:aliases[tolower(given.stage)]
        endif

        let language = s:Language()
        if empty(language)
            throw 'RGA: this is not an HLSL or GLSL shader'
        endif
        let settings = language ==# 'hlsl' ? s:ResolveHlsl(given) : s:ResolveGlsl(given)
        let settings.language = language
        let settings.asic = get(given, 'asic', s:Option('asic'))
        let settings.args = given.args
        return settings
    endfunction

    function! s:ResolveHlsl(given) abort
        let functions = rga#Functions(getline(1, '$'))
        let entries = filter(copy(functions), '!empty(v:val.stage)')
        let last = get(b:, 'rga_last', {})
        let default = s:Option('entry')

        " Without a name, prefer the entry point under the cursor, then the one
        " used the last time, then the default one, and finally the first one.
        let entry = get(a:given, 'entry', '')
        if empty(entry)
            let below = filter(copy(entries),
                \ 'v:val.first <= line(".") && line(".") <= v:val.last')
            let defined = !empty(filter(copy(functions), 'v:val.name ==# default'))
            let entry = !empty(below) ? below[0].name :
                \ has_key(last, 'entry') ? last.entry :
                \ defined || empty(entries) ? default : entries[0].name
        endif

        let stage = get(a:given, 'stage', '')
        if empty(stage)
            let match = filter(copy(entries), 'v:val.name ==# entry')
            let stage = !empty(match) ? match[0].stage : s:FileStage()
        endif
        if empty(stage) && get(last, 'entry', '') ==# entry
            let stage = last.stage
        endif
        if empty(stage)
            throw 'RGA: unknown stage for ' . entry . ', use e.g. :Rga -stage=ps ' . entry
        endif

        let model = substitute(get(a:given, 'model', s:Option('model')), '\.', '_', 'g')
        let model = substitute(model, '^\a\+_', '', '')
        let [major, minor] = (split(model, '_') + ['0', '0'])[:1]
        if (stage ==# 'ms' || stage ==# 'as') && major * 100 + minor < 605
            let model = '6_5'
        endif
        return {'entry': entry, 'stage': stage, 'model': stage . '_' . model}
    endfunction

    function! s:ResolveGlsl(given) abort
        if get(a:given, 'entry', 'main') !=# 'main'
            throw 'RGA: the entry point of GLSL shaders is always main'
        endif
        let stage = get(a:given, 'stage', s:FileStage())
        if empty(stage)
            let text = join(getline(1, '$'), "\n")
            let pragma = matchstr(text, '#pragma\s\+shader_stage(\zs\w\+')
            let stage = has_key(s:aliases, pragma) ? s:aliases[pragma] :
                \ text =~# '\<local_size_[xyz]\>' ? 'cs' :
                \ text =~# '\<gl_Position\s*=' ? 'vs' :
                \ get(get(b:, 'rga_last', {}), 'stage', '')
        endif
        if empty(stage)
            throw 'RGA: unknown stage, use e.g. :Rga -stage=frag'
        endif
        return {'entry': 'main', 'stage': stage, 'model': s:glsl_flags[stage]}
    endfunction
" }

" Compilation: {
    function! s:Start(settings) abort
        if !has('job')
            throw 'RGA: this needs a Vim with +job'
        endif
        let source = expand('%:p')
        if empty(source) || !empty(&buftype)
            throw 'RGA: the shader needs to be saved to a file first'
        endif
        let path = expand(s:Option('path'))
        if !executable(path)
            throw 'RGA: cannot run ' . path . ', set g:rga_path to the rga executable'
        endif

        let args = s:Option('args') + a:settings.args
        if a:settings.language ==# 'hlsl' && index(args, '--gpso') < 0 &&
            \ index(['hs', 'ds', 'gs', 'as'], a:settings.stage) >= 0
            throw 'RGA: ' . a:settings.stage . ' needs a full pipeline, see :help rga-pipelines'
        endif

        let s:writing = 1
        try
            update
        catch
            throw 'RGA: could not save the shader, ' . v:exception
        finally
            let s:writing = 0
        endtry

        " Only the latest compilation matters.
        if has_key(s:run, 'job') && job_status(s:run.job) ==# 'run'
            call job_stop(s:run.job)
        endif

        " RGA leaves files behind in its working directory, so it gets its own.
        let directory = tr(tempname(), '\', '/')
        call mkdir(directory, 'p')
        let b:rga_last = a:settings
        let s:run = {'settings': a:settings, 'source': source,
            \ 'directory': directory, 'copies': {}, 'window': win_getid(),
            \ 'split': s:Option('split'), 'quickfix': s:Option('quickfix'),
            \ 'comments': s:Option('comments'),
            \ 'filetype': s:Option('filetype'), 'start': reltime()}

        call s:Launch(s:run, [exepath(path)] + s:Arguments(s:run) + args)
    endfunction

    function! s:Launch(run, command) abort
        let a:run.command = a:command
        let a:run.job = job_start(a:command, {
            \ 'cwd': a:run.directory, 'in_io': 'null',
            \ 'out_io': 'file', 'out_name': a:run.directory . '/log', 'err_io': 'out',
            \ 'exit_cb': function('s:OnExit', [a:run])})
        if job_status(a:run.job) ==# 'fail'
            throw 'RGA: could not start ' . a:command[0]
        endif
    endfunction

    function! s:Arguments(run) abort
        let settings = a:run.settings
        let includes = map(copy(s:Option('include_paths')),
            \ 'substitute(fnamemodify(expand(v:val), ":p"), "[/\\\\]$", "", "")')
        let output = ['-c', settings.asic, '--isa', a:run.directory . '/out.isa',
            \ '-a', a:run.directory . '/out.csv']

        if settings.language ==# 'glsl'
            let name = 'shader.' . settings.model
            call s:CopyGlsl(a:run, a:run.source, name, includes, s:Option('defines'))
            return ['-s', 'vk-offline', '--' . settings.model,
                \ a:run.directory . '/' . name] + output
        endif

        let stage = '--' . settings.stage
        let arguments = ['-s', 'dx12'] + (s:Option('offline') ? ['--offline'] : [])
        let arguments += [stage, a:run.source, stage . '-entry', settings.entry]
        let arguments += [stage . '-model', settings.model] + output
        for define in s:Option('defines')
            let arguments += ['-D', define]
        endfor
        for include in includes
            let arguments += ['-I', include]
        endfor
        return arguments
    endfunction

    " RGA ignores defines and include paths for GLSL, and can only include files
    " with relative paths. So the shader and all that it includes are copied to
    " the same directory, where a:run.copies has the original of each copy.
    function! s:CopyGlsl(run, source, name, includes, defines) abort
        let a:run.copies[a:name] = a:source
        let lines = s:Read(a:source)
        for index in range(len(lines))
            let include = matchstr(lines[index], '^\s*#\s*include\s*["<]\zs[^">]\+')
            for directory in empty(include) ? [] : [fnamemodify(a:source, ':h')] + a:includes
                let path = simplify(tr(directory . '/' . include, '\', '/'))
                if !filereadable(path)
                    continue
                endif
                let known = filter(copy(a:run.copies), 'v:val ==# path')
                let name = empty(known) ?
                    \ 'include' . len(a:run.copies) . '.glsl' : keys(known)[0]
                if empty(known)
                    call s:CopyGlsl(a:run, path, name, a:includes, [])
                endif
                let lines[index] = '#include "' . name . '"'
                break
            endfor
        endfor

        if !empty(a:defines)
            let first = match(lines, '^\s*#\s*version\>') + 1
            let defines = map(copy(a:defines), '"#define " . ' .
                \ '(v:val =~# "=" ? substitute(v:val, "=", " ", "") : v:val . " 1")')
            call extend(lines, defines + ['#line ' . (first + 1)], first)
        endif
        call writefile(lines, a:run.directory . '/' . a:name)
    endfunction

    function! s:OnExit(run, job, status) abort
        let directory = a:run.directory
        if a:run isnot s:run
            call delete(directory, 'rf')
            return
        endif
        " Windows can't be changed from the command-line window, so wait for it.
        if !empty(getcmdwintype())
            call timer_start(200, {-> s:OnExit(a:run, a:job, a:status)})
            return
        endif

        let log = filereadable(directory . '/log') ? s:Read(directory . '/log') : []
        let s:log = [join(a:run.command), ''] + log
        " RGA exits with 0 even if it fails, so look for what it has written.
        let isa = []
        for file in sort(glob(directory . '/*.isa', 1, 1))
            let statistics = fnamemodify(file, ':r') . '.csv'
            call add(isa, {'name': fnamemodify(file, ':t:r'), 'lines': s:Read(file),
                \ 'statistics': filereadable(statistics) ? s:ParseStatistics(s:Read(statistics)) : {}})
        endfor

        " If a graphics shader has an error then RGA only complains about not
        " having a .gpso file. Giving it an empty one shows the actual error.
        if empty(isa) && index(a:run.command, '--gpso') < 0 &&
            \ match(log, '\.gpso file must be provided') >= 0
            call writefile([], directory . '/empty.gpso')
            call s:Launch(a:run, a:run.command + ['--gpso', directory . '/empty.gpso'])
            return
        endif

        let items = rga#ParseLog(log, a:run.source, a:run.copies, empty(isa))
        call delete(directory, 'rf')

        let settings = a:run.settings
        let title = printf('%s: %s (%s, %s)', fnamemodify(a:run.source, ':t'),
            \ settings.entry, settings.model, settings.asic)
        if empty(isa)
            call s:MarkOutdated()
            call s:ShowItems(items, a:run.quickfix)
            call s:Error('failed to compile ' . title)
        else
            call s:ShowIsa(a:run, title, isa)
            call s:ShowItems(items, 0)
            redraw
            echo printf('RGA: %s in %.2f s%s', title, reltimefloat(reltime(a:run.start)),
                \ empty(items) ? '' : ', with warnings (see :copen)')
        endif
        if exists('#User#RgaDone')
            doautocmd <nomodeline> User RgaDone
        endif
    endfunction

    function! s:Read(file) abort
        return map(readfile(a:file), 'substitute(v:val, "\r$", "", "")')
    endfunction
" }

" Results: {
    " Turns the output of RGA into quickfix items.
    function! rga#ParseLog(log, source, copies, failed) abort
        let items = []
        let others = []
        for line in a:log
            let dxc = matchlist(line, '^\(.\{-}\):\(\d\+\):\(\d\+\): ' .
                \ '\(fatal error\|error\|warning\|note\): \(.*\)$')
            let glsl = matchlist(line, '^\(ERROR\|WARNING\): \(.\{-}\):\(\d\+\): \(.*\)$')
            if !empty(dxc)
                let [file, lnum, column, kind, text] = dxc[1:5]
            elseif !empty(glsl)
                let [kind, file, lnum, text] = glsl[1:4]
                let column = 0
            else
                if line =~? '^\%(fatal \)\?error: *\S'
                    call add(others, {'text': line, 'type': 'E'})
                endif
                continue
            endif
            if file =~# '^<'
                continue
            endif
            " These are copies of the shader, either made by RGA or by us.
            if file ==# 'hlsl.hlsl' || file =~# 'rga-temp-out'
                let file = a:source
            endif
            let file = get(a:copies, matchstr(file, '[^/\\]*$'), file)
            let type = kind =~? 'error' ? 'E' : kind ==? 'warning' ? 'W' : 'N'
            let item = {'filename': fnamemodify(file, ':p'), 'lnum': str2nr(lnum),
                \ 'col': str2nr(column), 'text': text, 'type': type}
            if index(items, item) < 0
                call add(items, item)
            endif
        endfor

        if a:failed && empty(filter(copy(items), 'v:val.type ==# "E"'))
            let items += !empty(others) ? others :
                \ map(filter(copy(a:log), 'v:val =~# "\\S"'), '{"text": v:val}')
            if empty(items)
                let items = [{'text': 'RGA did not write any output', 'type': 'E'}]
            endif
        endif
        return items
    endfunction

    " Never touches a quickfix list which came from something else.
    function! s:ShowItems(items, open) abort
        let ours = getqflist({'title': 0}).title ==# 'RGA'
        if empty(a:items) && !ours
            return
        endif
        call setqflist([], ours ? 'r' : ' ', {'title': 'RGA', 'items': a:items})
        if empty(a:items)
            cclose
        elseif a:open
            let window = win_getid()
            botright copen
            call win_gotoid(window)
        endif
    endfunction

    function! s:ShowIsa(run, title, isa) abort
        let settings = a:run.settings
        let key = join([tolower(tr(a:run.source, '\', '/')), settings.entry,
            \ settings.stage, settings.asic], '|')
        let history = get(s:history, key, {})
        let s:history[key] = history
        " Compiling without changing anything shouldn't lose what was before.
        if has_key(history, 'current') && history.current !=# a:isa
            let history.previous = history.current
        endif
        let history.current = a:isa

        let s:view = {'key': key, 'title': a:title, 'outdated': 0, 'split': a:run.split,
            \ 'comments': a:run.comments, 'filetype': a:run.filetype}
        call s:Render()
        call s:ShowWindow('isa', a:run.window, a:run.split)
    endfunction

    " Old ISA is kept when compilation fails, but shouldn't be mistaken for new.
    function! s:MarkOutdated() abort
        if !empty(s:view)
            let s:view.outdated = 1
            call s:Render()
        endif
    endfunction

    function! s:Baseline() abort
        let history = s:history[s:view.key]
        return get(history, 'pinned', get(history, 'previous', []))
    endfunction

    function! s:Render() abort
        let history = s:history[s:view.key]
        let baseline = s:Baseline()
        let pinned = has_key(history, 'pinned')
        call s:SetBuffer('isa', ['; ' . (s:view.outdated ? 'OUTDATED ' : '') . s:view.title]
            \ + s:Format(history.current, baseline, pinned))
        if bufwinid(s:names.before) >= 0
            let title = empty(baseline) ? '; NOTHING BEFORE ' :
                \ pinned ? '; PINNED ' : '; BEFORE '
            call s:SetBuffer('before', [title . s:view.title] + s:Format(baseline, [], 0))
            diffupdate
        endif
    endfunction

    function! s:Format(isa, baseline, pinned) abort
        let lines = []
        for part in a:isa
            let same = filter(copy(a:baseline), 'v:val.name ==# part.name')
            let before = empty(same) ? {} : same[0].statistics
            if len(a:isa) > 1
                let lines += ['; ' . part.name]
            endif
            let lines += s:FormatStatistics(part.statistics, before, a:pinned) + ['']
            " These are the address and encoding, labels are used for branches.
            let lines += s:view.comments ? part.lines :
                \ map(copy(part.lines), 'substitute(v:val, "\\s*// \\x\\{12}:.*$", "", "")')
        endfor
        return lines
    endfunction

    " Turns a header and a line of values into a dictionary.
    function! s:ParseStatistics(lines) abort
        let statistics = {}
        if len(a:lines) >= 2
            let values = split(a:lines[1], ',', 1)
            for [index, name] in map(split(a:lines[0], ',', 1), '[v:key, v:val]')
                " Anything which isn't known is written as N/A.
                if get(values, index, '') =~# '^\d\+$'
                    let statistics[name] = str2nr(values[index])
                endif
            endfor
            if has_key(statistics, 'VGPR_SPILLS') && has_key(statistics, 'SGPR_SPILLS')
                let statistics.SPILLS = statistics.VGPR_SPILLS + statistics.SGPR_SPILLS
            endif
        endif
        return statistics
    endfunction

    function! s:FormatStatistics(statistics, before, pinned) abort
        let parts = []
        for [label, name, limit, unit] in [
            \ ['VGPRs', 'USED_VGPRs', 'AVAILABLE_VGPRs', ''],
            \ ['SGPRs', 'USED_SGPRs', 'AVAILABLE_SGPRs', ''],
            \ ['Spills', 'SPILLS', '', ''],
            \ ['Scratch', 'SCRATCH_MEM', '', ''],
            \ ['Code', 'ISA_SIZE', '', ' bytes']]
            if !has_key(a:statistics, name)
                continue
            endif
            let value = a:statistics[name]
            let change = value - get(a:before, name, value)
            call add(parts, label . ' ' . value .
                \ (has_key(a:statistics, limit) ? '/' . a:statistics[limit] : '') . unit .
                \ (change == 0 ? '' : printf(' (%+d)', change)))
        endfor
        if empty(parts)
            return []
        endif
        return ['; ' . join(parts, '   ') . (a:pinned ? '   [vs pinned]' : '')]
    endfunction

    function! s:SetBuffer(name, lines) abort
        let buffer = bufadd(s:names[a:name])
        if !bufloaded(buffer)
            call setbufvar(buffer, '&buftype', 'nofile')
            call setbufvar(buffer, '&swapfile', 0)
            silent call bufload(buffer)
            call setbufvar(buffer, '&bufhidden', 'hide')
            call setbufvar(buffer, '&undolevels', -1)
            call setbufvar(buffer, '&filetype', s:view.filetype)
        endif
        " Lines are replaced in place, as that keeps the view where it was.
        call setbufvar(buffer, '&modifiable', 1)
        call setbufline(buffer, 1, a:lines)
        silent call deletebufline(buffer, len(a:lines) + 1, '$')
        call setbufvar(buffer, '&modifiable', 0)
    endfunction

    function! s:ShowWindow(name, from, split) abort
        if bufwinid(s:names[a:name]) >= 0
            return
        endif
        let window = win_getid()
        call win_gotoid(a:from)
        execute 'keepalt' a:split 'split'
        execute 'keepalt buffer' bufadd(s:names[a:name])
        setlocal nowrap nofoldenable nospell
        call win_gotoid(window)
    endfunction
" }
