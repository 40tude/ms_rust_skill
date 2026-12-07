#Requires -Version 7.0
<#
.SYNOPSIS
    Builds the ms-rust Claude Code plugin from Microsoft's all.txt.

.DESCRIPTION
    1. Optionally downloads the latest all.txt (-Download).
    2. Reads the "last generated on" date: it versions the skill and the plugin.
    3. Extracts the reference lint set (TOML) for the setup-lints skill.
    4. Cleans the prose (tags, anchors, links, images). Code blocks are never touched.
    5. Splits the file into one Markdown file per non-empty section, with stable names.
    6. Generates SKILL.md from SKILL.template.md (date + guideline index).
    7. Sets the plugin version in plugin.json.

.PARAMETER Download
    Download the latest all.txt from microsoft.github.io before building.

.PARAMETER Revision
    Plugin revision for the same guideline date (default 0). Use it to ship a fix
    of the plugin itself when Microsoft did not publish a new all.txt.
    Version = <date> when 0, <date>.<Revision> otherwise.

.EXAMPLE
    ./tools/build.ps1 -Download

.EXAMPLE
    ./tools/build.ps1 -Revision 1 -Verbose
#>
[CmdletBinding()]
param(
    [switch]$Download,
    [ValidateRange(0, 999)]
    [int]$Revision = 0
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

# ===========================================================================
# PATHS
# ===========================================================================
$SourceUrl    = 'https://microsoft.github.io/rust-guidelines/agents/all.txt'
$ToolsDir     = $PSScriptRoot
$RepoRoot     = Split-Path -Parent $ToolsDir
$PluginDir    = Join-Path $RepoRoot 'plugins/ms-rust'
$SkillDir     = Join-Path $PluginDir 'skills/ms-rust'
$GuideDir     = Join-Path $SkillDir 'guidelines'
$LintsFile    = Join-Path $PluginDir 'skills/setup-lints/lints.toml'
$PluginJson   = Join-Path $PluginDir '.claude-plugin/plugin.json'
$SourceFile   = Join-Path $ToolsDir 'all.txt'
$TemplateFile = Join-Path $ToolsDir 'SKILL.template.md'

# Above this size (in estimated tokens) a guideline file is flagged:
# Claude's Read tool refuses files of about 25k tokens.
$MaxTokens = 20000

# ===========================================================================
# CONFIGURATION
# ===========================================================================

# When to read each guideline file. Key = file slug (file name without .md).
# A section that Microsoft adds later and that is missing here still gets an
# index entry (title + ids) and the build prints a warning: add a hint here.
$ReadWhen = [ordered]@{
    'universal'             = 'ALWAYS, for every Rust task, before any other file.'
    'correctness'           = 'Panics vs errors, panic messages, any `unsafe` code, soundness.'
    'project'               = 'Creating a crate or workspace, Cargo.toml layout, edition, MSRV.'
    'application'           = 'Binaries (CLI, service, desktop app): app-level errors (anyhow), allocator, target-cpu.'
    'documentation'         = 'Doc comments, module docs, `pub use` re-exports.'
    'ai'                    = 'API shape for AI-assisted coding, design docs, tests that must not be tautological.'
    'performance'           = 'Hot paths, allocations, collection capacity, hashers, async yield points, throughput.'
    'macros'                = 'Declarative or procedural macros.'
    'ffi'                   = 'FFI boundaries, C interop, dynamic libraries (DLL, .so).'
    'libs_building'         = 'Library crates: Cargo features, `-sys` crates, building out of the box.'
    'libs_interoperability' = 'Library public API: external types, Send, `impl AsRef`/IO/RangeBounds parameters, native handles.'
    'libs_resilience'       = 'Library internals: statics, mockable I/O, re-exports, test utilities, strong types, builders, logging.'
    'libs_ux'               = 'Library API design: errors, construction, generics vs dyn, async fn, modules, preludes, parameters.'
}

# Images cannot be read by Claude: each one is replaced by text.
# Key = exact text to find in all.txt, value = replacement.
$ImageReplacements = [ordered]@{
    "> <div style=`"background-color:white;`">`n>`n> ![TEXT](M-TYPES-SEND.png)`n>`n> </div>" =
        '> (Diagram omitted: relative cost of atomics and uncontended locks vs thread-per-core code.)'

    '![TEXT](M-DOC-INLINE_BAD.png)' = @'
Rendered rustdoc without `#[doc(inline)]` (an opaque block):

```text
Re-Exports
----------
pub use view::*;
```
'@

    '![TEXT](M-DOC-INLINE_GOOD.png)' = @'
Rendered rustdoc with `#[doc(inline)]` (the item is listed with its summary):

```text
View -- A view over a configuration of type T, containing data for a specific context.
```
'@

    '![TEXT](M-FIRST-DOC-SENTENCE_GOOD.png)' = @'
```text
alloc      Memory allocation APIs.
any        Utilities for dynamic typing or type reflection.
arch       SIMD and vendor intrinsics module.
array      Utilities for the array primitive type.
ascii      Operations on ASCII strings and characters.
backtrace  Support for capturing a stack backtrace of an OS thread.
borrow     A module for working with borrowed data.
boxed      The `Box<T>` type for heap allocation.
```
'@

    '![TEXT](M-FIRST-DOC-SENTENCE_BAD.png)' = @'
```text
DuplicateKeysError  If you try to merge two Contexts together which have duplicate
                    keys, this is the error you get.
Fragment            Contains a single layer of configuration data (from one source)
                    which can be merged with data from other sources to yield a
                    merged fragment to be deserialized into a concrete configuration
                    type.
MergedContext
View                A view over a configuration of type T, containing data for a
                    specific context.
```
'@
}

# ===========================================================================
# HELPERS
# ===========================================================================

function Write-Utf8Lf([string]$Path, [string]$Text) {
    # UTF-8 without BOM, LF line endings, single trailing newline.
    $Text = ($Text -replace "`r`n", "`n").TrimEnd("`n") + "`n"
    [System.IO.File]::WriteAllText($Path, $Text, [System.Text.UTF8Encoding]::new($false))
}

# Applies $Transform to prose only: fenced code blocks (``` ... ```), including
# fences inside blockquotes ("> ```"), are copied unchanged.
function Update-Prose([string[]]$Lines, [scriptblock]$Transform) {
    $out = [System.Collections.Generic.List[string]]::new()
    $prose = [System.Collections.Generic.List[string]]::new()
    $inFence = $false
    foreach ($line in $Lines) {
        $isFence = $line -match '^\s*(>\s*)*```'
        if ($inFence) {
            $out.Add($line)
            if ($isFence) { $inFence = $false }
            continue
        }
        if ($isFence) {
            if ($prose.Count) { $out.AddRange([string[]]((& $Transform ($prose -join "`n")) -split "`n")); $prose.Clear() }
            $out.Add($line)
            $inFence = $true
            continue
        }
        $prose.Add($line)
    }
    if ($prose.Count) { $out.AddRange([string[]]((& $Transform ($prose -join "`n")) -split "`n")) }
    return , $out.ToArray()
}

$CleanProse = {
    param([string]$t)
    $ml = [System.Text.RegularExpressions.RegexOptions]::Multiline
    $sl = [System.Text.RegularExpressions.RegexOptions]::Singleline
    # <why>text</why> -> **Why:** text
    $t = [regex]::Replace($t, '<why>(.*?)</why>', '**Why:** $1', $sl)
    # <version>1.0</version> -> Version: 1.0
    $t = [regex]::Replace($t, '<version>([\d.]+)</version>', 'Version: $1')
    # Empty decoration tags (<alert></alert>, <tip></tip>...)
    $t = [regex]::Replace($t, '<([a-z]+)>\s*</\1>\s*', '')
    # Footnotes: <sup>1</sup> -> [1], <footnotes> wrapper -> removed
    $t = [regex]::Replace($t, '<sup>([^<]+)</sup>', '[$1]')
    $t = [regex]::Replace($t, '</?footnotes>[ \t]*', '')
    # mdBook anchors "{ #M-FOO }": removed, the "(M-FOO)" id stays in the title
    $t = [regex]::Replace($t, '\s*\{\s*#[A-Za-z0-9_-]+\s*\}', '')
    # Inline links [text](target) -> text (images "![..](..)" excluded)
    $t = [regex]::Replace($t, '(?<!!)\[([^\]]+)\]\([^)\s]+\)', '$1')
    # Reference-style uses [text][LABEL] -> text
    $t = [regex]::Replace($t, '(?<!!)\[([^\]]+)\]\[[^\]]*\]', '$1')
    # Reference-style definitions "[LABEL]: target" -> removed
    $t = [regex]::Replace($t, '^[ \t]*\[[^\]]+\]:[ \t]+\S.*$\n?', '', $ml)
    # Shortcut references [M-FOO] -> M-FOO
    $t = [regex]::Replace($t, '\[(M-[A-Z0-9-]+)\]', '$1')
    return $t
}

function Get-Slug([string]$Title) {
    $s = $Title.ToLowerInvariant()
    $s = $s -replace '\bguidelines\b', ''
    $s = $s -replace '\blibraries\b', 'libs'
    $s = $s -replace '[^a-z0-9]+', '_'
    return $s.Trim('_')
}

# ===========================================================================
# 1. SOURCE
# ===========================================================================
if ($Download -or -not (Test-Path $SourceFile)) {
    Write-Host "Downloading $SourceUrl"
    Invoke-WebRequest -Uri $SourceUrl -OutFile $SourceFile
}
$raw = (Get-Content -Raw -LiteralPath $SourceFile) -replace "`r`n", "`n"

# ===========================================================================
# 2. DATE -> VERSION
# ===========================================================================
$m = [regex]::Match($raw, 'It was last generated on:\s*(\d{4}-\d{2}-\d{2})')
if (-not $m.Success) {
    throw "No 'It was last generated on: YYYY-MM-DD' line in $SourceFile. Check the upstream format."
}
$Date = $m.Groups[1].Value
$Version = if ($Revision -gt 0) { "$($Date -replace '-', '.').$Revision" } else { $Date -replace '-', '.' }
Write-Host "Guidelines date: $Date -> plugin version $Version"

# ===========================================================================
# 3. LINTS (raw TOML, before any cleaning)
# ===========================================================================
$lintBlocks = [regex]::Matches($raw, '```toml\n(\[lints\.(?:rust|clippy)\]\n.*?)```', 'Singleline')
if ($lintBlocks.Count -ne 2) {
    throw "Expected 2 TOML lint blocks ([lints.rust], [lints.clippy]), found $($lintBlocks.Count)."
}
$lintsToml = @"
# Lint set of the Microsoft Pragmatic Rust Guidelines, copied verbatim.
# Source: $SourceUrl
# Guidelines date: $Date
# (c) Microsoft Corporation, MIT license.

$($lintBlocks[0].Groups[1].Value.TrimEnd())

$($lintBlocks[1].Groups[1].Value.TrimEnd())
"@
Write-Utf8Lf $LintsFile $lintsToml
Write-Host "Wrote lints.toml"

# ===========================================================================
# 4. IMAGES + PROSE CLEANING
# ===========================================================================
foreach ($old in $ImageReplacements.Keys) {
    if (-not $raw.Contains($old)) {
        Write-Warning "Image pattern not found (upstream changed?): $(($old -split "`n")[0])"
        continue
    }
    $raw = $raw.Replace($old, $ImageReplacements[$old].Replace("`r`n", "`n"))
}
$lines = Update-Prose ($raw -split "`n") $CleanProse
$left = $lines | Select-String -Pattern '!\[[^\]]*\]\([^)]+\)'
if ($left) { Write-Warning "Images left, add a replacement: $($left.Line -join ' | ')" }

# ===========================================================================
# 5. SPLIT ("---" outside code blocks, one file per non-empty section)
# ===========================================================================
$sections = [System.Collections.Generic.List[object]]::new()
$current = [System.Collections.Generic.List[string]]::new()
$inFence = $false
foreach ($line in $lines + '---') {
    if ($line -match '^\s*(>\s*)*```') { $inFence = -not $inFence }
    if (-not $inFence -and $line -match '^---\s*$') {
        $sections.Add($current.ToArray()); $current.Clear(); continue
    }
    $current.Add($line)
}

if (Test-Path $GuideDir) { Remove-Item -Recurse -Force $GuideDir }
New-Item -ItemType Directory -Path $GuideDir | Out-Null

$index = [System.Collections.Generic.List[object]]::new()
foreach ($sec in $sections) {
    $h1 = [array]::FindIndex([string[]]$sec, [Predicate[string]] { param($l) $l -match '^# \S' })
    if ($h1 -lt 0) { continue }
    $title = $sec[$h1] -replace '^# ', ''
    if ($title -eq 'Pragmatic Rust Guidelines') { continue }   # file header
    $body = $sec[$h1..($sec.Count - 1)]
    if (-not (($body | Select-Object -Skip 1) -match '\S')) {
        Write-Verbose "Skipped empty section: $title"
        continue
    }
    $slug = Get-Slug $title
    $ids = [regex]::Matches(($body -join "`n"), '(?m)^## .*\((M-[A-Z0-9-]+)\)') | ForEach-Object { $_.Groups[1].Value }
    $text = ($body -join "`n") -replace "`n{4,}", "`n`n`n"
    Write-Utf8Lf (Join-Path $GuideDir "$slug.md") $text
    $tokens = [math]::Round($text.Length / 4)
    if ($tokens -gt $MaxTokens) { Write-Warning "$slug.md is ~$tokens tokens (limit $MaxTokens): split it." }
    if (-not $ReadWhen.Contains($slug)) { Write-Warning "New section '$title' ($slug): add a hint to `$ReadWhen." }
    $index.Add([pscustomobject]@{ Slug = $slug; Title = $title; Ids = @($ids); Tokens = $tokens })
    Write-Host ("Wrote guidelines/{0,-28} {1,2} ids  ~{2,5} tokens" -f "$slug.md", @($ids).Count, $tokens)
}

# ===========================================================================
# 6. SKILL.md
# ===========================================================================
# Known slugs first, in $ReadWhen order (universal first), then new ones.
$ordered = @($ReadWhen.Keys | ForEach-Object { $k = $_; $index | Where-Object Slug -eq $k }) +
           @($index | Where-Object { -not $ReadWhen.Contains($_.Slug) })
$indexMd = ($ordered | ForEach-Object {
    $when = if ($ReadWhen.Contains($_.Slug)) { $ReadWhen[$_.Slug] } else { '(new section, no hint yet: read it when its title matches the task)' }
    @"
### ``guidelines/$($_.Slug).md`` - $($_.Title)
- Read when: $when
- Ids: $($_.Ids -join ', ')
"@
}) -join "`n`n"

$skill = (Get-Content -Raw -LiteralPath $TemplateFile) -replace "`r`n", "`n"
$skill = $skill.Replace('{{DATE}}', $Date).Replace('{{INDEX}}', $indexMd)
if ($skill -match '\{\{[A-Z]+\}\}') { throw "Unresolved placeholder in SKILL.md: $($Matches[0])" }
Write-Utf8Lf (Join-Path $SkillDir 'SKILL.md') $skill
Write-Host "Wrote SKILL.md ($(($skill -split "`n").Count) lines)"

# ===========================================================================
# 7. PLUGIN VERSION
# ===========================================================================
$pj = Get-Content -Raw -LiteralPath $PluginJson | ConvertFrom-Json -AsHashtable
$pj['version'] = $Version
Write-Utf8Lf $PluginJson ($pj | ConvertTo-Json -Depth 10)
Write-Host "plugin.json version: $Version"

$total = ($index | Measure-Object Tokens -Sum).Sum
Write-Host -ForegroundColor Green ("Done: {0} guideline files, {1} ids, ~{2} tokens in total." -f $index.Count, ($index | ForEach-Object { $_.Ids.Count } | Measure-Object -Sum).Sum, $total)
if (Get-Command claude -ErrorAction SilentlyContinue) {
    Write-Host 'Validating plugin and marketplace...'
    claude plugin validate $RepoRoot
}
