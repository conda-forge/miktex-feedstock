# ctan.org redirects to a random mirror and some of them time out.
let repo = "https://mirrors.mit.edu/CTAN/systems/win32/miktex/tm/packages/"

if $nu.os-info.name == "windows" {
  # Repackage the upstream portable installation.
  let install_prefix = $"($env.LIBRARY_PREFIX)\\miktex"
  let common_install = $"($install_prefix)\\texmfs\\install"
  let setup = [
    --verbose
    $"--local-package-repository=($env.SRC_DIR)\\repo"
    --package-set=essential
  ]

  # install the beast...
  ^.\miktexsetup_standalone.exe ...$setup download
  (^.\miktexsetup_standalone.exe ...$setup
    --use-registry=no
    $"--portable=($install_prefix)"
    $"--common-config=($install_prefix)\\texmfs\\config"
    $"--common-data=($install_prefix)\\texmfs\\data"
    $"--common-install=($common_install)"
    install)

  # build the wrapper: pandoc expects commands like pdflatex to be exe files,
  # batch files do not work
  # add exe versions for all commands...
  mkdir $env.SCRIPTS
  let bin = $"($common_install)/miktex/bin/x64" | str replace --all '\' '/'
  ^bash -euc $"build-symlink-exe.sh ($bin)/*.exe ${SCRIPTS}"

} else {
  # Build from source. Self-contained layout: binaries in $PREFIX/bin, TEXMF
  # roots in $PREFIX/texmfs (found relative to the executable => relocatable).

  # the bootstrap package files are fetched from here during the build
  $env.MIKTEX_REPOSITORY = $repo
  if $nu.os-info.name == "macos" {
    # the core library uses FSEvents but only links the frameworks in the app bundle build
    $env.LDFLAGS = $"($env.LDFLAGS? | default '') -framework CoreFoundation -framework CoreServices"
  }
  # The kpathsea emulation defines index()/rindex() macros that break newer
  # ICU headers; libc has both functions.
  let defs = "-DHAVE_INDEX -DHAVE_RINDEX"
  $env.CFLAGS = $"($env.CFLAGS? | default '') ($defs)"
  # dvisvgm relies on <cstdint> being included transitively (not with gcc >= 13).
  $env.CXXFLAGS = $"($env.CXXFLAGS? | default '') ($defs) -include cstdint"

  (^cmake -S . -B build -G Ninja
    ...($env.CMAKE_ARGS? | default "" | split row " " | where $it != "")
    -DCMAKE_BUILD_TYPE=Release
    $"-DCMAKE_INSTALL_PREFIX=($env.PREFIX)"
    -DCMAKE_INSTALL_LIBDIR=lib
    -DMIKTEX_NO_MACOS_BUNDLE=ON
    -DMIKTEX_SELF_CONTAINED=ON
    -DMIKTEX_MPM_AUTO_INSTALL=ON
    -DWITH_UI_QT=OFF
    -DWITH_MAN_PAGES=OFF
    # not packaged on conda-forge
    -DUSE_SYSTEM_MSPACK=OFF
    # conda-forge's mpfi lacks mpfi_inits2/mpfi_clears
    -DUSE_SYSTEM_MPFI=OFF)
  try {
    ^cmake --build build --parallel $env.CPU_COUNT
  } catch {
    # the build runs its own tools; they only say why they failed in their logs
    for f in (glob build/sandbox/miktex/log/*.log) {
      print $"==> ($f)"
      print (open --raw $f | lines | last 40 | str join "\n")
    }
    error make {msg: "cmake build failed"}
  }
  ^cmake --install build

  # Finish the setup inside $PREFIX the way the Windows package does:
  # "portable", i.e. config, data and installed packages all live in
  # $PREFIX/texmfs instead of ~/.miktex.
  let prefix = $env.PREFIX
  $env.HOME = $"($env.SRC_DIR)/home"
  mkdir $env.HOME
  $env.PATH = ($env.PATH | prepend $"($prefix)/bin")
  ^miktexsetup $"--portable=($prefix)" --package-set=essential finish
  # Relative paths are unimplemented on unix; the prefix in here is rewritten
  # when the package is installed.
  $"[Auto]
Config=Portable

[Paths]
UserConfig=($prefix)/texmfs/config
UserData=($prefix)/texmfs/data
UserInstall=($prefix)/texmfs/install

[Setup]
Version=($env.PKG_VERSION)
" | save --force $"($prefix)/texmfs/config/miktex/config/miktexstartup.ini"
  # pdflatex, kpsewhich, ... are links to the miktex-* executables.
  ^initexmf $"--set-config-value=[Core]UserLinkTargetDirectory=($prefix)/bin"
  ^initexmf --mklinks
}

# Make miktex install packages automatically *without* asking...
^initexmf --set-config-value "[MPM]AutoInstall=1"
# Update package database...
^miktex packages update-package-database --repository $repo

# latex packages which are needed by nbconvert and probably other pdf producers
# this is just a convenience install: miktex will install any missing package on the fly
(^miktex packages install --repository $repo
  adjustbox booktabs collectbox fancyvrb ifoddpage mptopdf ucs url caption xcolor upquote ulem mathpazo)
# additional packages from Library/miktex/texmfs/install/tpm/packages in r-base=4.3.3 build
# (l3backend is no longer a package of its own, l3kernel ships it)
(^miktex packages install --repository $repo
  amsfonts amsmath atbegshi atveryend babel bigintcalc bitset cm dvips ec
  epstopdf-pkg etex etoolbox gettitlestring graphics-cfg graphics-def
  graphics helvetic hycolor hyperref iftex inconsolata infwarerr intcalc
  jknappen knuth-lib kvdefinekeys kvoptions kvsetkeys l3kernel
  latex-firstaid latex-fonts latex-tools lm ltxbase ltxcmds metafont
  miktex-etex miktex-latex miktex-metafont miktex-pdftex modes pdfescape
  pdftex pdftexcmds plain psnfss refcount rerunfilecheck rsfs stringenc
  tex-ini-files texinfo times unicode-data uniquecounter xkeyval)

# Update packages and filename database...
^miktex packages update --repository $repo
^miktex fndb refresh

# Build logs do not belong in the package (and contain the build prefix).
let texmfs = if $nu.os-info.name == "windows" { $"($env.LIBRARY_PREFIX)/miktex/texmfs" } else { $"($env.PREFIX)/texmfs" }
rm -rf ($texmfs | path join data miktex log)
