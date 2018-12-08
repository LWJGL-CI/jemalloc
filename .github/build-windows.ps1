# Build the LWJGL DLL in an x64 or ARM64 MSVC developer shell, from the repository root.
$ErrorActionPreference = 'Stop'

$cpuFlags = switch ($env:VSCMD_ARG_TGT_ARCH) {
    'x64'   { '/arch:SSE4.2' }
    'arm64' { '/D__aarch64__' }
    default { throw "Unsupported MSVC target: $env:VSCMD_ARG_TGT_ARCH" }
}

# The fork carries one CI commit on top of the upstream release and may lack its Git tag.
$revision = git rev-parse HEAD~1
if ($LASTEXITCODE) { throw 'Cannot determine the upstream revision' }
$release = Select-String -Path ChangeLog -Pattern '^\* (\d+)\.(\d+)\.(\d+) ' | Select-Object -First 1
if (!$release) { throw 'Cannot determine the jemalloc release' }
$major, $minor, $bugfix = $release.Matches[0].Groups[1..3].Value
$values = @{
    jemalloc_version        = "$major.$minor.$bugfix-0-g$revision"
    jemalloc_version_major  = $major
    jemalloc_version_minor  = $minor
    jemalloc_version_bugfix = $bugfix
    jemalloc_version_nrev   = 0
    jemalloc_version_gid    = $revision
    install_suffix          = ''
    private_namespace       = 'je_'
    je_                     = 'je_'
}

# 64-bit Windows configuration matching JEMALLOC_PARAMS in lwjgl.yml.
$defines = @{
    JEMALLOC_USABLE_SIZE_CONST = 'const'
    JEMALLOC_CONFIG_ENV = ''
    JEMALLOC_CONFIG_FILE = ''
    LG_SIZEOF_PTR = 'LG_SIZEOF_PTR_WIN'
    JEMALLOC_PREFIX = '"je_"'
    JEMALLOC_CPREFIX = '"JE_"'
    JEMALLOC_PRIVATE_NAMESPACE = 'je_'
    CPU_SPINWAIT = 'YieldProcessor()'
    HAVE_CPU_SPINWAIT = 1
    LG_VADDR = 48
    JEMALLOC_TLS_MODEL = ''
    LG_PAGE = 12
    LG_HUGEPAGE = 21
    JEMALLOC_INTERNAL_UNREACHABLE = 'abort'
    JEMALLOC_INTERNAL_FFSLL = 'ffsll'
    JEMALLOC_INTERNAL_FFSL = 'ffsl'
    JEMALLOC_INTERNAL_FFS = 'ffs'
    JEMALLOC_CACHE_OBLIVIOUS = ''
    LG_SIZEOF_INT = 2
    LG_SIZEOF_LONG = 2
    LG_SIZEOF_LONG_LONG = 3
    LG_SIZEOF_INTMAX_T = 3
    JEMALLOC_CONFIG_MALLOC_CONF = '""'
    JEMALLOC_ZERO_REALLOC_DEFAULT_FREE = ''
}

function Expand-JemallocHeader($name) {
    $text = Get-Content -Raw "include/jemalloc/$name.h.in"
    $text = $text -creplace '(?m)^#undef (\w+)\r?$', {
        $key = $_.Groups[1].Value
        if ($defines.ContainsKey($key)) { "#define $key $($defines[$key])" }
    }
    $text -creplace '@(\w+)@', {
        $key = $_.Groups[1].Value
        if (!$values.ContainsKey($key)) { throw "Unknown substitution in $name.h.in: $key" }
        $values[$key]
    }
}

$headers = 'build/include/jemalloc'
New-Item -ItemType Directory -Force "$headers/internal", 'lib' | Out-Null
Expand-JemallocHeader internal/jemalloc_internal_defs | Set-Content "$headers/internal/jemalloc_internal_defs.h"
Expand-JemallocHeader internal/jemalloc_preamble | Set-Content "$headers/internal/jemalloc_preamble.h"
# The DLL uses je_ names directly, so no consumer-side renaming is needed.
@(
    '#pragma once'
    Expand-JemallocHeader jemalloc_defs
    Expand-JemallocHeader jemalloc_macros
    Expand-JemallocHeader jemalloc_protos
    Expand-JemallocHeader jemalloc_typedefs
) | Set-Content "$headers/jemalloc.h"

$project = Get-Item msvc/projects/vc2022/jemalloc/jemalloc.vcxproj
$sources = ([xml](Get-Content -Raw $project)).Project.ItemGroup.ClCompile.Include |
    ForEach-Object { Join-Path $project.DirectoryName $_ }
if (!$sources) { throw 'No jemalloc sources found in the MSVC project' }

Write-Host "Building jemalloc $($values.jemalloc_version) for $env:VSCMD_ARG_TGT_ARCH"
cl /nologo /LD /MT /W3 /Ox /EHsc /GF /Gy /GL /GR- /GS- /MP /DNDEBUG $cpuFlags `
    /D_REENTRANT /DDLLEXPORT /DJEMALLOC_NO_PRIVATE_NAMESPACE /Ibuild/include /Iinclude/msvc_compat /Iinclude `
    /Fobuild\ /Felib\jemalloc.dll @sources /link /OPT:REF,ICF /LTCG
if ($LASTEXITCODE) { throw "MSVC build failed with exit code $LASTEXITCODE" }
