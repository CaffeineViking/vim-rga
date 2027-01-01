# vim-rga

View the AMD ISA of the shader you're editing in a split, with the [Radeon GPU Analyzer](https://github.com/GPUOpen-Tools/radeon_gpu_analyzer) (RGA). Supports HLSL (DirectX 12) and GLSL (Vulkan).

- `:Rga` compiles the entry point under the cursor in the background, and finds its stage by itself.
- `:RgaReplay` compiles again with the same options, and `:RgaAuto` does so each time you save.
- The ISA starts with its register use, spills and code size, and how your last edit changed them.
- `:RgaDiff` compares the ISA with that from before the edit, or from when you used `:RgaPin`.
- Errors go to the quickfix list.

## Setup

Needs Vim 8.2+ and [RGA](https://github.com/GPUOpen-Tools/radeon_gpu_analyzer/releases) (tested with 2.15.1). HLSL only works on Windows.

```vim
Plugin 'CaffeineViking/vim-rga'
Plugin 'CaffeineViking/rdna.vim' " Optional, highlights the ISA.

let g:rga_path = 'C:/Tools/rga/rga.exe'
let g:rga_asic = 'gfx1100'
nmap <Leader>i <Plug>(rga)
nmap <Leader>r <Plug>(rga-replay)
nmap <Leader>d <Plug>(rga-diff)
```

## Usage

```vim
:Rga                              " Entry point under the cursor.
:Rga CSMain                       " A specific one.
:Rga -asic=gfx1201 -model=6_6     " Another GPU and shader model.
:Rga -stage=ps Shade              " When the stage can't be guessed.
```

See `:help rga` for the defines, include paths and other settings, and the limitations.
