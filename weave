#!/usr/bin/env elvish
# weave - tiny package weaver for release binaries and scripts, written in Elvish.
#
# Sources : github:owner/repo  gitlab:group/repo  codeberg:owner/repo  (or full URLs)
# Kinds   : release assets (binaries, tar/zip archives, AppImages)
#           repo files     (bash / POSIX sh / .elv scripts, via path=...)
# Layout  : $WEAVE_HOME/store/<name>/<version>/...   (versions kept, so rollback is a relink)
#           $WEAVE_BIN/<link> -> store/...           (default ~/.local/bin)
#
# Imperative:
#   weave add github:BurntSushi/ripgrep rg --bin=rg
#   weave add codeberg:user/tools mytool --path=scripts/mytool.sh --ref=main
#   weave update [-n] [name...]      (-n = dry run)
#   weave rollback <name> [version]
#   weave list | remove <name>...
#
# Declarative (optional) - ~/.config/weave/weave.toml (or .yaml/.yml, needs yq):
#   [ripgrep]
#   source = "github:BurntSushi/ripgrep"
#   bin    = "rg"
#
#   [nvim]
#   source = "github:neovim/neovim"
#   asset  = "nvim-linux-x86_64\\.tar\\.gz$"
#   bin    = "nvim"
#
#   [mytool]
#   source = "codeberg:user/tools"
#   path   = "scripts/mytool.sh"
#   ref    = "main"
#   # other keys: tag (pin a release), link, interpreter
#   weave sync [--prune]
#
# Env: WEAVE_HOME WEAVE_BIN WEAVE_CONFIG WEAVE_MANIFEST WEAVE_KEEP (default 3)
#      GITHUB_TOKEN GITLAB_TOKEN CODEBERG_TOKEN (optional, for rate limits/private repos)
# Needs: elvish >= 0.21, curl, tar, unzip (for zip), sha256sum, find

use str
use re
use os
use path

# ---------------------------------------------------------------- helpers

fn j {|@p| str:join '' $p }
fn say {|@a| echo '::' $@a >&2 }
fn warn {|@a| echo '!!' $@a >&2 }
fn die {|@a| fail (str:join ' ' $a) }
fn opt {|m k def| if (has-key $m $k) { put $m[$k] } else { put $def } }
fn env-or {|k def|
  if (and (has-env $k) (not-eq (get-env $k) '')) { get-env $k } else { put $def }
}
fn san {|v| str:replace / _ $v }
fn succeeds {|f|
  try {
    $f > /dev/null 2>&1
    put $true
  } catch _ {
    put $false
  }
}
fn errmsg {|e|
  try { put $e[reason][content] } catch _ { put (to-string $e[reason]) }
}

var home = $E:HOME
var data = (env-or WEAVE_HOME (j (env-or XDG_DATA_HOME (j $home '/.local/share')) '/weave'))
var cfg = (env-or WEAVE_CONFIG (j (env-or XDG_CONFIG_HOME (j $home '/.config')) '/weave'))
var bin-dir = (env-or WEAVE_BIN (j $home '/.local/bin'))
var store = (j $data '/store')
var tmp-root = (j $data '/tmp')
var state-file = (j $data '/state.json')
var keep = (num (env-or WEAVE_KEEP 3))

fn init { mkdir -p $store $tmp-root $bin-dir }

# ---------------------------------------------------------------- state (JSON)

fn load-state {
  if (not (os:exists $state-file)) {
    put [&]
    return
  }
  from-json < $state-file
}

fn save-state {|s|
  mkdir -p $data
  put $s | to-json > (j $state-file '.tmp')
  mv (j $state-file '.tmp') $state-file
}

# ---------------------------------------------------------------- manifest (TOML subset / YAML via yq)

fn unescape {|s|
  set s = (str:replace '\"' '"' $s)
  set s = (str:replace '\\' '\' $s)
  put $s
}

fn toml-value {|v|
  set v = (str:trim-space $v)
  if (re:match '^"' $v) {
    var m = [(re:find '^"((?:[^"\\]|\\.)*)"' $v)]
    if (> (count $m) 0) {
      put (unescape $m[0][groups][1][text])
      return
    }
  }
  if (re:match "^'" $v) {
    var m = [(re:find "^'([^']*)'" $v)]
    if (> (count $m) 0) {
      put $m[0][groups][1][text]
      return
    }
  }
  set v = (str:trim-space (re:replace '\s+#.*$' '' $v))
  if (eq $v true) {
    put $true
  } elif (eq $v false) {
    put $false
  } else {
    put $v
  }
}

# Supports: [section], key = "string" / 'literal' / true / false / bare, # comments.
fn parse-toml {|fpath|
  var out = [&]
  var cur = ''
  for line [(cat $fpath)] {
    var l = (str:trim-space $line)
    if (or (eq $l '') (str:has-prefix $l '#')) { continue }
    var sec = [(re:find '^\[(.+)\]\s*(?:#.*)?$' $l)]
    if (> (count $sec) 0) {
      set cur = (str:trim (str:trim-space $sec[0][groups][1][text]) '"')
      if (not (has-key $out $cur)) { set out = (assoc $out $cur [&]) }
      continue
    }
    var kv = [(re:find '^([A-Za-z0-9_-]+)\s*=\s*(.*)$' $l)]
    if (and (> (count $kv) 0) (not-eq $cur '')) {
      var k = $kv[0][groups][1][text]
      var v = (toml-value $kv[0][groups][2][text])
      set out = (assoc $out $cur (assoc $out[$cur] $k $v))
    }
  }
  put $out
}

fn load-yaml {|fpath|
  if (not (has-external yq)) { die 'YAML manifests need yq in PATH (or use TOML)' }
  try {
    yq -o=json '.' $fpath | from-json
  } catch _ {
    yq '.' $fpath | from-json
  }
}

fn load-manifest {
  var cands = [(env-or WEAVE_MANIFEST '') (j $cfg '/weave.toml') (j $cfg '/weave.yaml') (j $cfg '/weave.yml')]
  for c $cands {
    if (and (not-eq $c '') (os:exists $c)) {
      if (re:match '\.ya?ml$' $c) { load-yaml $c } else { parse-toml $c }
      return
    }
  }
  die 'no manifest found (looked in ' $cfg ', or set WEAVE_MANIFEST)'
}

# ---------------------------------------------------------------- specs

fn parse-source {|src|
  var forge = ''
  var slug = ''
  if (re:match '^(github|gitlab|codeberg):' $src) {
    var parts = [(str:split &max=2 ':' $src)]
    set forge = $parts[0]
    set slug = $parts[1]
  } elif (re:match '^https?://' $src) {
    var rest = (re:replace '^https?://' '' $src)
    var parts = [(str:split &max=2 '/' $rest)]
    var hosts = [&'github.com'=github &'gitlab.com'=gitlab &'codeberg.org'=codeberg]
    if (not (has-key $hosts $parts[0])) { die 'unsupported host:' $parts[0] }
    set forge = $hosts[$parts[0]]
    set slug = $parts[1]
  } elif (re:match '^[^/:]+/[^/:]+$' $src) {
    set forge = github
    set slug = $src
  } else {
    die 'cannot parse source:' $src '(expected github:owner/repo, gitlab:group/repo, codeberg:owner/repo)'
  }
  set slug = (re:replace '(\.git)?/*$' '' $slug)
  if (eq $forge gitlab) {
    set slug = (re:replace '/-/.*$' '' $slug)
  } else {
    var seg = [(str:split / $slug)]
    if (> (count $seg) 2) { set slug = (j $seg[0] '/' $seg[1]) }
  }
  put [&forge=$forge &slug=$slug]
}

fn norm-spec {|name raw|
  var src = (to-string (opt $raw source ''))
  if (eq $src '') { die 'entry' $name 'has no source' }
  var s = (parse-source $src)
  var fpath = (to-string (opt $raw path ''))
  var kind = release
  if (not-eq $fpath '') { set kind = file }
  put [
    &name=$name &forge=$s[forge] &slug=$s[slug] &kind=$kind
    &asset=(to-string (opt $raw asset ''))
    &bin=(to-string (opt $raw bin $name))
    &path=$fpath
    &ref=(to-string (opt $raw ref ''))
    &tag=(to-string (opt $raw tag ''))
    &link=(to-string (opt $raw link $name))
    &interpreter=(to-string (opt $raw interpreter ''))
  ]
}

# ---------------------------------------------------------------- network

fn auth-headers {|forge|
  if (and (eq $forge github) (has-env GITHUB_TOKEN)) {
    put [-H (j 'Authorization: Bearer ' (get-env GITHUB_TOKEN))]
  } elif (and (eq $forge gitlab) (has-env GITLAB_TOKEN)) {
    put [-H (j 'PRIVATE-TOKEN: ' (get-env GITLAB_TOKEN))]
  } elif (and (eq $forge codeberg) (has-env CODEBERG_TOKEN)) {
    put [-H (j 'Authorization: token ' (get-env CODEBERG_TOKEN))]
  } else {
    put []
  }
}

fn api-get {|forge url|
  var hdr = (auth-headers $forge)
  curl -fsSL -H 'User-Agent: weave' $@hdr $url | from-json
}

fn download {|forge url dest &bar=$false|
  var hdr = (auth-headers $forge)
  var flags = [-fsSL]
  if $bar { set flags = [-fSL --progress-bar] }
  curl $@flags --retry 2 -H 'User-Agent: weave' $@hdr -o $dest $url
}

# normalized release: [&tag=... &assets=[[&name=... &url=...] ...]]
fn fetch-release {|forge slug tag|
  var assets = []
  var tagname = ''
  if (eq $forge gitlab) {
    var enc = (str:replace / '%2F' $slug)
    var raw = $nil
    if (eq $tag '') {
      set raw = (api-get $forge (j 'https://gitlab.com/api/v4/projects/' $enc '/releases?per_page=1'))
      if (== (count $raw) 0) { die 'no releases found for' $slug }
      set raw = $raw[0]
    } else {
      set raw = (api-get $forge (j 'https://gitlab.com/api/v4/projects/' $enc '/releases/' $tag))
    }
    set tagname = $raw[tag_name]
    for l $raw[assets][links] {
      var u = (if (has-key $l direct_asset_url) { put $l[direct_asset_url] } else { put $l[url] })
      set assets = [$@assets [&name=$l[name] &url=$u]]
    }
  } else {
    var base = (if (eq $forge github) { put 'https://api.github.com/repos/' } else { put 'https://codeberg.org/api/v1/repos/' })
    var suffix = latest
    if (not-eq $tag '') { set suffix = (j 'tags/' $tag) }
    var raw = (api-get $forge (j $base $slug '/releases/' $suffix))
    set tagname = $raw[tag_name]
    for a $raw[assets] {
      set assets = [$@assets [&name=$a[name] &url=$a[browser_download_url]]]
    }
  }
  put [&tag=$tagname &assets=$assets]
}

# ---------------------------------------------------------------- asset picking

var junk-re = '(?i)(\.(sha256|sha512|sha1|md5|sig|asc|pem|sbom|json|jsonl|txt|deb|rpm|apk|msi|dmg|pkg|exe|zsync|minisig|sum|bundle)$|checksum|sha256sum)'
var other-os-re = '(?i)(darwin|macos|osx|apple|windows|win32|win64|freebsd|netbsd|openbsd|android|illumos|solaris)'

fn arch-re {
  var m = (uname -m)
  var table = [
    &x86_64='(?i)(x86[_-]64|amd64|x64|linux-?64)'
    &aarch64='(?i)(aarch64|arm64)'
    &armv7l='(?i)(armv7|armhf)'
    &i686='(?i)(i[3-6]86|linux32)'
  ]
  if (has-key $table $m) { put $table[$m] } else { put (j '(?i)' $m) }
}

fn pick-asset {|assets user-re|
  var cands = []
  if (not-eq $user-re '') {
    for a $assets {
      if (re:match $user-re $a[name]) { set cands = [$@cands $a] }
    }
  } else {
    var ar = (arch-re)
    for a $assets {
      var n = $a[name]
      if (and (re:match $ar $n) (not (re:match $junk-re $n)) (not (re:match $other-os-re $n))) {
        set cands = [$@cands $a]
      }
    }
    var lin = []
    for c $cands {
      if (re:match '(?i)linux' $c[name]) { set lin = [$@lin $c] }
    }
    if (> (count $lin) 0) { set cands = $lin }
  }
  if (== (count $cands) 0) {
    var names = []
    for a $assets { set names = [$@names $a[name]] }
    die 'no matching asset; set asset=<regex>. available:' (str:join ', ' $names)
  }
  if (> (count $cands) 1) {
    var names = []
    for c $cands { set names = [$@names $c[name]] }
    warn 'several matching assets, picking' $cands[0][name] '- others:' (str:join ', ' $names[1..])
  }
  put $cands[0]
}

# ---------------------------------------------------------------- fetching artifacts

fn raw-urls {|forge slug ref fpath|
  if (eq $forge github) {
    put (j 'https://raw.githubusercontent.com/' $slug '/' $ref '/' $fpath)
  } elif (eq $forge gitlab) {
    put (j 'https://gitlab.com/' $slug '/-/raw/' $ref '/' $fpath)
  } else {
    for kind [branch tag commit] {
      put (j 'https://codeberg.org/' $slug '/raw/' $kind '/' $ref '/' $fpath)
    }
  }
}

# for scripts the "version" is the first 12 chars of the content sha256
fn fetch-file {|spec tmp cur|
  var refs = [main master]
  if (not-eq $spec[ref] '') { set refs = [$spec[ref]] }
  var dest = (j $tmp '/' (path:base $spec[path]))
  var ok = $false
  for r $refs {
    if $ok { break }
    for u [(raw-urls $spec[forge] $spec[slug] $r $spec[path])] {
      if (succeeds { download $spec[forge] $u $dest }) {
        set ok = $true
        break
      }
    }
  }
  if (not $ok) { die 'could not download' $spec[path] 'from' $spec[forge]':'$spec[slug] '(tried refs:' (str:join ', ' $refs)')' }
  var parts = [(str:split ' ' (sha256sum $dest))]
  var ver = (re:replace '^(.{12}).*$' '$1' $parts[0])
  if (eq $ver $cur) {
    put [&same=$true &version=$ver]
  } else {
    put [&same=$false &version=$ver &file=$dest &filename=(path:base $spec[path])]
  }
}

fn fetch-release-art {|spec tmp cur dry|
  var rel = (fetch-release $spec[forge] $spec[slug] $spec[tag])
  if (eq $rel[tag] $cur) {
    put [&same=$true &version=$rel[tag]]
    return
  }
  if $dry {
    put [&same=$false &version=$rel[tag]]
    return
  }
  var a = (pick-asset $rel[assets] $spec[asset])
  var dest = (j $tmp '/' $a[name])
  say 'downloading' $a[name]
  download $spec[forge] $a[url] $dest &bar=$true
  put [&same=$false &version=$rel[tag] &file=$dest &filename=$a[name]]
}

fn fetch {|spec tmp cur dry|
  if (eq $spec[kind] file) {
    fetch-file $spec $tmp $cur
  } else {
    fetch-release-art $spec $tmp $cur $dry
  }
}

# ---------------------------------------------------------------- placing into the store

fn shortest {|l|
  var best = $l[0]
  for x $l {
    if (< (count $x) (count $best)) { set best = $x }
  }
  put $best
}

fn find-bin {|vdir bin|
  var exact = []
  var pre = []
  for f [(find $vdir -type f)] {
    var b = (path:base $f)
    if (eq $b $bin) {
      set exact = [$@exact $f]
    } elif (str:has-prefix $b $bin) {
      set pre = [$@pre $f]
    }
  }
  var pick = ''
  if (> (count $exact) 0) {
    set pick = (shortest $exact)
  } elif (> (count $pre) 0) {
    set pick = (shortest $pre)
  } else {
    die 'could not find an executable called' $bin 'in the archive; set bin=<name>'
  }
  chmod +x $pick
  put (str:trim-prefix $pick (j $vdir '/'))
}

fn unpack {|file fname vdir bin|
  if (re:match '(?i)\.(tar(\.(gz|xz|bz2|zst))?|tgz|txz|tbz2)$' $fname) {
    tar -xf $file -C $vdir
  } elif (re:match '(?i)\.zip$' $fname) {
    unzip -q -o $file -d $vdir
  } elif (re:match '(?i)\.gz$' $fname) {
    gunzip -c $file > (j $vdir '/' $bin)
  } else {
    mv $file (j $vdir '/' $bin)
  }
  find-bin $vdir $bin
}

fn check-shebang {|line|
  var words = [(str:split ' ' (str:trim-space (str:trim-prefix $line '#!')))]
  var prog = (path:base $words[0])
  if (and (eq $prog env) (> (count $words) 1)) {
    var k = 1
    if (and (str:has-prefix $words[1] '-') (> (count $words) 2)) { set k = 2 }
    set prog = $words[$k]
  }
  if (not (has-external $prog)) { warn 'interpreter not found in PATH:' $prog }
}

# returns the path that should be linked (the script itself, or a tiny wrapper)
fn script-entry {|fpath interp|
  chmod +x $fpath
  var first = [(head -n 1 $fpath)]
  if (and (== (count $first) 1) (str:has-prefix $first[0] '#!') (eq $interp '')) {
    check-shebang $first[0]
    put $fpath
    return
  }
  var i = $interp
  if (eq $i '') {
    if (re:match '\.elv$' $fpath) {
      set i = elvish
    } elif (re:match '\.bash$' $fpath) {
      set i = bash
    } elif (re:match '\.sh$' $fpath) {
      set i = sh
    } else {
      die 'script has no shebang and unknown extension; set interpreter=<name>'
    }
  }
  if (not (has-external $i)) { warn 'interpreter not found in PATH:' $i }
  var w = (j $fpath '.weave-run')
  printf "#!/bin/sh\nexec %s '%s' \"$@\"\n" $i $fpath > $w
  chmod +x $w
  put $w
}

fn link-bin {|link target|
  var dest = (j $bin-dir '/' $link)
  mkdir -p $bin-dir
  var is-file = (succeeds { test -e $dest })
  var is-link = (succeeds { test -L $dest })
  if (and $is-file (not $is-link)) {
    die 'refusing to overwrite' $dest '(not a symlink); remove it or set link=<other name>'
  }
  ln -sfn $target $dest
}

fn place {|spec art|
  var name = $spec[name]
  var vdir = (j $store '/' $name '/' (san $art[version]))
  rm -rf $vdir
  mkdir -p $vdir
  var rel = ''
  if (eq $spec[kind] file) {
    var dst = (j $vdir '/' (path:base $spec[path]))
    mv $art[file] $dst
    set rel = (str:trim-prefix (script-entry $dst $spec[interpreter]) (j $vdir '/'))
  } else {
    set rel = (unpack $art[file] $art[filename] $vdir $spec[bin])
  }
  link-bin $spec[link] (j $vdir '/' $rel)
  put $rel
}

# ---------------------------------------------------------------- install / update core

fn install-spec {|spec &force=$false &dry=$false &origin=''|
  init
  var name = $spec[name]
  var st = (load-state)
  var cur = ''
  var old = [&]
  if (has-key $st $name) {
    set old = $st[$name]
    set cur = $old[current]
  }
  if $force { set cur = '' }
  var tmp = (mktemp -d -p $tmp-root)
  try {
    var art = (fetch $spec $tmp $cur $dry)
    if $art[same] {
      say (j $name ' is up to date (' $cur ')')
      return
    }
    if $dry {
      var from = (if (eq $cur '') { put 'new' } else { put $cur })
      say (j $name ': ' $from ' -> ' $art[version])
      return
    }
    var rel = (place $spec $art)

    var vs = (opt $old versions [])
    if (not (has-value $vs $art[version])) { set vs = [$@vs $art[version]] }
    var excess = (- (count $vs) $keep)
    var kept = []
    for v $vs {
      if (and (> $excess 0) (not-eq $v $art[version])) {
        rm -rf (j $store '/' $name '/' (san $v))
        set excess = (- $excess 1)
      } else {
        set kept = [$@kept $v]
      }
    }
    var o = $origin
    if (eq $o '') { set o = (opt $old origin cli) }
    set st = (load-state)
    set st = (assoc $st $name [&spec=$spec &current=$art[version] &versions=$kept &bin=$rel &held=$false &origin=$o])
    save-state $st
    say (j 'installed ' $name ' ' $art[version] ' -> ' $bin-dir '/' $spec[link])
  } finally {
    rm -rf $tmp
  }
}

# ---------------------------------------------------------------- commands

fn parse-args {|argv bools|
  var pos = []
  var opts = [&]
  var i = (num 0)
  var n = (count $argv)
  while (< $i $n) {
    var a = $argv[$i]
    if (str:has-prefix $a '--') {
      var kv = [(str:split &max=2 '=' (str:trim-prefix $a '--'))]
      if (> (count $kv) 1) {
        set opts = (assoc $opts $kv[0] $kv[1])
      } elif (has-value $bools $kv[0]) {
        set opts = (assoc $opts $kv[0] $true)
      } else {
        set i = (+ $i 1)
        if (>= $i $n) { die 'option --'$kv[0] 'needs a value' }
        set opts = (assoc $opts $kv[0] $argv[$i])
      }
    } elif (eq $a -n) {
      set opts = (assoc $opts dry $true)
    } else {
      set pos = [$@pos $a]
    }
    set i = (+ $i 1)
  }
  put [&pos=$pos &opts=$opts]
}

fn cmd-add {|argv|
  var p = (parse-args $argv [force])
  if (== (count $p[pos]) 0) { die 'usage: weave add <source> [name] [--asset=re] [--bin=x] [--path=f] [--ref=r] [--tag=t] [--link=l] [--interpreter=i]' }
  var src = $p[pos][0]
  var parsed = (parse-source $src)
  var name = (path:base $parsed[slug])
  if (> (count $p[pos]) 1) { set name = $p[pos][1] }
  var raw = (assoc $p[opts] source $src)
  install-spec (norm-spec $name $raw) &force=(opt $p[opts] force $false) &origin=cli
}

fn cmd-remove {|argv|
  var st = (load-state)
  for n $argv {
    if (not (has-key $st $n)) {
      warn 'not installed:' $n
      continue
    }
    var dest = (j $bin-dir '/' $st[$n][spec][link])
    if (succeeds { test -L $dest }) { rm -f $dest }
    rm -rf (j $store '/' $n)
    set st = (dissoc $st $n)
    say 'removed' $n
  }
  save-state $st
}

fn cmd-sync {|argv|
  var p = (parse-args $argv [prune])
  var m = (load-manifest)
  for n [(keys $m | order)] {
    try {
      var spec = (norm-spec $n $m[$n])
      var st = (load-state)
      var force = $false
      if (and (has-key $st $n) (not (eq $st[$n][spec] $spec))) {
        say $n ': spec changed, reinstalling'
        set force = $true
      }
      install-spec $spec &force=$force &origin=manifest
    } catch e {
      warn $n ': ' (errmsg $e)
    }
  }
  var st = (load-state)
  for n [(keys $st | order)] {
    if (and (eq (opt $st[$n] origin cli) manifest) (not (has-key $m $n))) {
      if (opt $p[opts] prune $false) {
        say 'pruning' $n
        cmd-remove [$n]
      } else {
        warn $n 'is no longer in the manifest (use sync --prune to remove)'
      }
    }
  }
}

fn cmd-update {|argv|
  var p = (parse-args $argv [dry])
  var dry = (opt $p[opts] dry $false)
  var st = (load-state)
  var names = $p[pos]
  var targets = $names
  if (== (count $names) 0) { set targets = [(keys $st | order)] }
  for n $targets {
    if (not (has-key $st $n)) {
      warn 'not installed:' $n
      continue
    }
    var rec = $st[$n]
    if (and (== (count $names) 0) $rec[held]) {
      say $n ': held after rollback, skipping (run: weave update' $n ')'
      continue
    }
    try {
      install-spec $rec[spec] &dry=$dry
    } catch e {
      warn $n ': ' (errmsg $e)
    }
  }
}

fn cmd-rollback {|argv|
  if (== (count $argv) 0) { die 'usage: weave rollback <name> [version]' }
  var name = $argv[0]
  var st = (load-state)
  if (not (has-key $st $name)) { die 'not installed:' $name }
  var rec = $st[$name]
  var vs = $rec[versions]
  var target = ''
  if (> (count $argv) 1) {
    set target = $argv[1]
    if (not (has-value $vs $target)) { die 'version not kept:' $target '- available:' (str:join ', ' $vs) }
  } else {
    var idx = (num 0)
    var i = (num 0)
    for v $vs {
      if (eq $v $rec[current]) { set idx = $i }
      set i = (+ $i 1)
    }
    if (== $idx 0) { die 'no older version kept for' $name }
    set target = $vs[(- $idx 1)]
  }
  var vdir = (j $store '/' $name '/' (san $target))
  if (not (os:exists $vdir)) { die 'version directory is missing:' $vdir }
  link-bin $rec[spec][link] (j $vdir '/' $rec[bin])
  set st = (assoc $st $name (assoc (assoc $rec current $target) held $true))
  save-state $st
  say (j $name ': rolled back ' $rec[current] ' -> ' $target ' (held; update skips it until you run: weave update ' $name ')')
}

fn cmd-list {
  var st = (load-state)
  if (== (count $st) 0) {
    say 'nothing installed'
    return
  }
  for n [(keys $st | order)] {
    var r = $st[$n]
    var flag = ''
    if $r[held] { set flag = ' [held]' }
    printf "%-18s %-16s %s:%s%s\n" $n $r[current] $r[spec][forge] $r[spec][slug] $flag
    if (> (count $r[versions]) 1) {
      printf "%-18s kept: %s\n" '' (str:join ' ' $r[versions])
    }
  }
}

fn usage {
  echo 'weave - fetch and keep binaries and scripts from GitHub, GitLab and Codeberg

  weave add <source> [name] [--asset=re] [--bin=x] [--path=f] [--ref=r] [--tag=t] [--link=l]
  weave sync [--prune]          install/update everything in the manifest (optional)
  weave update [-n] [name...]   update all (or the named), -n only shows what would change
  weave rollback <name> [ver]   go back to the previous kept version
  weave list
  weave remove <name>...

source: github:owner/repo | gitlab:group/repo | codeberg:owner/repo | URL
manifest: ~/.config/weave/weave.toml (or .yaml/.yml with yq)'
}

fn main {|argv|
  if (== (count $argv) 0) {
    usage
    return
  }
  var cmd = $argv[0]
  var rest = $argv[1..]
  if (eq $cmd add) {
    cmd-add $rest
  } elif (eq $cmd sync) {
    cmd-sync $rest
  } elif (eq $cmd update) {
    cmd-update $rest
  } elif (eq $cmd rollback) {
    cmd-rollback $rest
  } elif (eq $cmd list) {
    cmd-list
  } elif (or (eq $cmd remove) (eq $cmd rm)) {
    cmd-remove $rest
  } elif (has-value [help -h --help] $cmd) {
    usage
  } else {
    usage
    die 'unknown command:' $cmd
  }
}

try {
  main $args
} catch e {
  echo 'weave: '(errmsg $e) >&2
  exit 1
}
