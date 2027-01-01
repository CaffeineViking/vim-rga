# vim-rga

View the AMD ISA of the shader you're editing in a split, with the [Radeon GPU Analyzer](https://github.com/GPUOpen-Tools/radeon_gpu_analyzer) (RGA). Supports HLSL (DirectX 12) and GLSL (Vulkan).

- `:Rga` compiles the entry point under the cursor in the background, and finds its stage by itself. Use it again to compile with the same options, or set `g:rga_auto` to do that each time you save.
- The ISA starts with its register use, spills and code size.
- Errors go to the quickfix list.

## Setup

Needs Vim 8.2+ and [RGA](https://github.com/GPUOpen-Tools/radeon_gpu_analyzer/releases) (tested with 2.15.1). HLSL only works on Windows.

```vim
Plugin 'CaffeineViking/vim-rga'
Plugin 'CaffeineViking/rdna.vim' " Optional, highlights the ISA and jumps between labels and registers.

let g:rga_path = 'C:/Tools/rga/rga.exe'
let g:rga_asic = 'gfx1100'
nmap <Leader>r <Plug>(rga)
```

## Usage

```vim
:Rga                              " Entry point under the cursor.
:Rga CSMain                       " A specific one.
:Rga -asic=gfx1201 -model=6_6     " Another GPU and shader model.
:Rga -DSHADOWS -DSAMPLES=4        " With defines.
:Rga -I../include                 " With an include path.
:Rga -stage=ps Shade              " When the stage can't be guessed.
```

See `:help rga` for the defines, include paths and other settings, and the limitations.
