{ config, lib, pkgs, ... }:

let
  inherit (pkgs) stdenv;
  username = "dagrevis";
  homeDirectory = if stdenv.hostPlatform.isLinux then "/home/${username}" else "/Users/${username}";
  dotfilesDirectory = "${homeDirectory}/Dotfiles";
  # The fonts build with a fixed nixpkgs, so a nixpkgs update does not patch them again.
  # The pin is nixos-unstable 26.11pre1097682.02c087f3fe67 from 2026-10-20, with fontforge 20251009.
  # To update it, put a new commit in url (nixos-version --revision gives the commit of the system).
  # Then put the output of nix-prefetch-url --unpack <url> in sha256. The fonts then build one time.
  recursive-nerd = (import (
    fetchTarball {
      url = "https://github.com/NixOS/nixpkgs/archive/02c087f3fe673c9e317f206a627cb6b910336dbe.tar.gz";
      sha256 = "1l60ar0j7j7jrrg4r7j4kscrih0qn2n0lslffzflhv86lyq650r2";
    }
  ) { inherit (stdenv.hostPlatform) system; }).callPackage ./recursive-nerd.nix { };
  claude-code = pkgs.callPackage ./claude-code.nix { };
  afk = pkgs.callPackage ./afk.nix { inherit dotfilesDirectory; };
  # The packages of the sbox image. They are Linux packages also on macOS, where
  # Docker Desktop runs the image in a Linux VM.
  sbox-pkgs = if stdenv.hostPlatform.isLinux then pkgs else import pkgs.path { system = "${stdenv.hostPlatform.parsed.cpu.name}-linux"; };
  sbox = pkgs.callPackage ./sbox.nix {
    inherit claude-code dotfilesDirectory;
    image = sbox-pkgs.callPackage ./sbox-image.nix {
      claude-code = sbox-pkgs.callPackage ./claude-code.nix { };
      inherit username;
      uid = if stdenv.hostPlatform.isLinux then 1001 else 501;
      gid = if stdenv.hostPlatform.isLinux then 100 else 20;
    };
  };
  fetch-logos = pkgs.callPackage ./fetch-logos.nix { src = /. + "${dotfilesDirectory}/fetch/logos"; };
  nix-rice = pkgs.callPackage (
    fetchTarball {
      url = "https://github.com/bertof/nix-rice/archive/refs/tags/v0.2.7.tar.gz";
      sha256 = "0kdh1f1cr0d8y4pcplzfgfkkif80drx3mjab9sfcss7svbr6wfd3";
    }
  ) {};
  brighten = hex:
    let
      rgba = nix-rice.color.hexToRgba hex;
      rgbaBrighter = nix-rice.color.brighten "10%" rgba;
      hexBrighter = nix-rice.color.toRgbHex rgbaBrighter;
    in
      hexBrighter;
  # Path of the Firefox profile directory, relative to the home directory. It is
  # the profile of the first install, or else the default profile. It is null if
  # Firefox did not start on this machine yet.
  firefoxProfile =
    let
      root = lib.findFirst (root: builtins.pathExists "${homeDirectory}/${root}/profiles.ini") null (
        if stdenv.hostPlatform.isDarwin then [ "Library/Application Support/Firefox" ] else [ ".config/mozilla/firefox" ".mozilla/firefox" ]
      );
      ini = (lib.foldl' (acc: line:
        let
          section = builtins.match "\\[(.+)]" line;
          pair = builtins.match "([^=]+)=(.*)" line;
        in
          if section != null then acc // { current = lib.head section; }
          else if pair != null then lib.recursiveUpdate acc { sections.${acc.current}.${lib.head pair} = lib.last pair; }
          else acc
      ) { current = null; sections = { }; } (lib.splitString "\n" (builtins.readFile "${homeDirectory}/${root}/profiles.ini"))).sections;
      sections = prefix: lib.attrValues (lib.filterAttrs (name: _: lib.hasPrefix prefix name) ini);
      paths = map (install: install.Default) (sections "Install")
        ++ map (profile: profile.Path) (lib.filter (profile: (profile.Default or null) == "1") (sections "Profile"));
    in
      if root == null || paths == [ ] then null else "${root}/${lib.head paths}";
  # Firefox installs each add-on of this policy from addons.mozilla.org one time,
  # at the first start of a profile without it. Then Firefox updates the add-on
  # as usual. Firefox enables the theme when it installs it. The key is the ID of
  # the add-on, and the value is its name in the URL of its page.
  firefox = pkgs.firefox.override {
    extraPolicies.ExtensionSettings = lib.mapAttrs (id: slug: {
      install_url = "https://addons.mozilla.org/firefox/downloads/latest/${slug}/latest.xpi";
      installation_mode = "normal_installed";
    }) {
      # Dark space
      # https://addons.mozilla.org/en-US/firefox/addon/nicothin-space/
      "{22b0eca1-8c02-4c0d-a5d7-6604ddd9836e}" = "nicothin-space";
      # Consent-O-Matic
      # https://addons.mozilla.org/en-US/firefox/addon/consent-o-matic/
      "gdpr@cavi.au.dk" = "consent-o-matic";
      # Dark Reader
      # https://addons.mozilla.org/en-US/firefox/addon/darkreader/
      "addon@darkreader.org" = "darkreader";
      # Don't Fuck With Paste
      # https://addons.mozilla.org/en-US/firefox/addon/don-t-fuck-with-paste/
      "DontFuckWithPaste@raim.ist" = "don-t-fuck-with-paste";
      # Firefox Multi-Account Containers
      # https://addons.mozilla.org/en-US/firefox/addon/multi-account-containers/
      "@testpilot-containers" = "multi-account-containers";
      # Pinboard WebExtension
      # https://addons.mozilla.org/en-US/firefox/addon/pinboard-webextension/
      "pinboard-webextension@helloworld.ro" = "pinboard-webextension";
      # Preact Developer Tools
      # https://addons.mozilla.org/en-US/firefox/addon/preact-devtools/
      "devtools@marvinh.dev" = "preact-devtools";
      # React Developer Tools
      # https://addons.mozilla.org/en-US/firefox/addon/react-devtools/
      "@react-devtools" = "react-devtools";
      # Simple Translate
      # https://addons.mozilla.org/en-US/firefox/addon/simple-translate/
      "simple-translate@sienori" = "simple-translate";
      # Tridactyl
      # https://addons.mozilla.org/en-US/firefox/addon/tridactyl-vim/
      "tridactyl.vim@cmcaine.co.uk" = "tridactyl-vim";
      # uBlock Origin
      # https://addons.mozilla.org/en-US/firefox/addon/ublock-origin/
      "uBlock0@raymondhill.net" = "ublock-origin";
      # Violentmonkey
      # https://addons.mozilla.org/en-US/firefox/addon/violentmonkey/
      "{aecec67f-0d10-4fa7-b7c7-609a2db280cf}" = "violentmonkey";
    };
    # Tridactyl reads ~/.tridactylrc through its native messenger.
    nativeMessagingHosts = [ pkgs.tridactyl-native ];
  };
  # Makes every kitty read its config again, which kitty does not do by itself.
  # kitty reads it again on SIGUSR1. "pkill kitty" finds
  # no kitty, because the process has the name of the nix wrapper,
  # .kitty-wrapped, so this function of kitty finds it by its command line.
  reloadKitty = ''
    $DRY_RUN_CMD ${pkgs.kitty}/bin/kitty +runpy 'from kitty.utils import reload_conf_in_all_kitties; reload_conf_in_all_kitties()' || true
  '';
  # Gives the theme of ~/.env to a tmux and a kitty that already run.
  applyTheme = ''
    PATH="${pkgs.tmux}/bin:${pkgs.kitty}/bin:$PATH" $DRY_RUN_CMD ${pkgs.bash}/bin/bash "$HOME/sh/apply-theme.sh" --force || true
  '';
in
{
  home.stateVersion = "23.05";

  home.username = username;
  home.homeDirectory = homeDirectory;

  # Let home-manager install and manage itself.
  programs.home-manager.enable = true;

  # Copy the apps to ~/Applications/Home Manager Apps, so that Spotlight finds
  # them. Spotlight does not follow the symlink that linkApps makes there,
  # which is the default before stateVersion 25.11.
  targets.darwin.copyApps.enable = stdenv.hostPlatform.isDarwin;
  targets.darwin.linkApps.enable = false;

  # {{{ Packages

  nixpkgs.config.allowUnfree = true;

  home.packages = with pkgs; [
    afk
    asciinema
    asdf-vm
    autojump
    bat
    cargo
    chafa
    claude-code
    cloc
    codex
    deno
    dig
    docker
    docker-compose
    eza
    fastfetch
    fd
    ffmpeg
    file
    fzf
    gcc
    gist
    git
    git-lfs
    delta
    gh
    gnumake
    gnupg
    htop
    id3v2
    imagemagick
    inetutils
    jq
    killall
    kitty
    less
    libnotify
    lsof
    lua
    man
    mkcert
    ncdu
    neovim
    nodejs
    openssl
    pandoc
    pass
    patchelf
    pinentry-curses
    postgresql
    prettierd
    pstree
    pv
    python3
    recursive
    recursive-nerd
    rename
    ripgrep
    sbox
    shellcheck
    sops
    sqlite
    stow
    tmux
    tmuxinator
    tree-sitter
    unzip
    wget
    wordnet
    xclip
    xkcdpass
    xev
    yarn
    yt-dlp
    zsh
    zsh-fzf-tab
    pnpm
    yalc
    # unfree:
    ngrok
  ] ++ lib.optionals stdenv.hostPlatform.isLinux [
    xdotool
    # On macOS, Firefox comes from outside of nix.
    firefox
  ];

  # }}}

  # {{{ Misc

  # https://github.com/NixOS/nixpkgs/issues/196651#issuecomment-1283814322
  manual.manpages.enable = false;

  # Manage fonts through fontconfig.
  fonts.fontconfig.enable = true;

  # fontconfig treats a cache as valid while the mtime of its dir stays the
  # same. Every mtime in the nix store is 1970, so the cache of
  # ~/.nix-profile/share/fonts keeps fonts that a new generation removed.
  home.activation.fontCache = lib.hm.dag.entryAfter [ "installPackages" "linkGeneration" ] ''
    $DRY_RUN_CMD ${pkgs.fontconfig}/bin/fc-cache -f
  '';

  # Do not display notifications about home-manager news.
  news.display = "silent";

  # }}}

  # {{{ Asdf

  home.sessionVariables.ASDF_SH = "${pkgs.asdf-vm.outPath}/etc/profile.d/asdf-prepare.sh";

  home.file.".tool-versions".source = "${dotfilesDirectory}/asdf/.tool-versions";

  # }}}

  # {{{ Neovim

  home.file.".config/nvim/init.lua".source = "${dotfilesDirectory}/neovim/.config/nvim/init.lua";
  home.file.".config/nvim/lua/".source = "${dotfilesDirectory}/neovim/.config/nvim/lua";
  home.file.".config/nvim/snippets/".source = "${dotfilesDirectory}/neovim/.config/nvim/snippets";

  # }}}

  # {{{ Zsh

  home.file.".zshrc".source = "${dotfilesDirectory}/zsh/.zshrc";
  home.file.".zshenv".source = "${dotfilesDirectory}/zsh/.zshenv";
  home.file."sh/".source = "${dotfilesDirectory}/sh/sh";

  # }}}

  # {{{ Themes

  # Every theme of sh/sh/themes, for shells and for kitty. THEME in ~/.env picks
  # one of them without a rebuild, see sh/sh/theme.sh.
  home.file.".config/themes" = {
    source = pkgs.linkFarm "themes" (lib.concatMap (file:
      let
        theme = lib.removeSuffix ".json" file;
        themeColors = builtins.fromJSON (builtins.readFile "${dotfilesDirectory}/sh/sh/themes/${file}");
      in [
        {
          name = "${theme}/theme.sh";
          path = pkgs.writeText "theme.sh" ''
            #!/usr/bin/env bash

            export THEME='${theme}'
            export THEME_BLACK='${themeColors.black}'
            export THEME_RED='${themeColors.red}'
            export THEME_GREEN='${themeColors.green}'
            export THEME_YELLOW='${themeColors.yellow}'
            export THEME_BLUE='${themeColors.blue}'
            export THEME_MAGENTA='${themeColors.magenta}'
            export THEME_CYAN='${themeColors.cyan}'
            export THEME_WHITE='${themeColors.white}'
            export THEME_BRIGHT_BLACK='${brighten themeColors.black}'
            export THEME_BRIGHT_RED='${brighten themeColors.red}'
            export THEME_BRIGHT_GREEN='${brighten themeColors.green}'
            export THEME_BRIGHT_YELLOW='${brighten themeColors.yellow}'
            export THEME_BRIGHT_BLUE='${brighten themeColors.blue}'
            export THEME_BRIGHT_MAGENTA='${brighten themeColors.magenta}'
            export THEME_BRIGHT_CYAN='${brighten themeColors.cyan}'
            export THEME_BRIGHT_WHITE='${brighten themeColors.white}'
            export THEME_ORANGE='${themeColors.orange}'
            export THEME_PINK='${themeColors.pink}'
            export THEME_COMMENT='${themeColors.comment}'
            export THEME_BG0='${themeColors.bg0}'
            export THEME_BG1='${themeColors.bg1}'
            export THEME_BG2='${themeColors.bg2}'
            export THEME_BG3='${themeColors.bg3}'
            export THEME_BG4='${themeColors.bg4}'
            export THEME_FG0='${themeColors.fg0}'
            export THEME_FG1='${themeColors.fg1}'
            export THEME_FG2='${themeColors.fg2}'
            export THEME_FG3='${themeColors.fg3}'
            export THEME_SEL0='${themeColors.sel0}'
            export THEME_SEL1='${themeColors.sel1}'
          '';
        }
        {
          name = "${theme}/kitty.conf";
          path = pkgs.writeText "kitty.conf" ''
            background ${themeColors.bg0}
            foreground ${themeColors.fg1}

            color0 ${themeColors.black}
            color1 ${themeColors.red}
            color2 ${themeColors.green}
            color3 ${themeColors.yellow}
            color4 ${themeColors.blue}
            color5 ${themeColors.magenta}
            color6 ${themeColors.cyan}
            color7 ${themeColors.white}

            color8 ${brighten themeColors.black}
            color9 ${brighten themeColors.red}
            color10 ${brighten themeColors.green}
            color11 ${brighten themeColors.yellow}
            color12 ${brighten themeColors.blue}
            color13 ${brighten themeColors.magenta}
            color14 ${brighten themeColors.cyan}
            color15 ${brighten themeColors.white}
          '';
        }
      ]
    ) (lib.attrNames (builtins.readDir "${dotfilesDirectory}/sh/sh/themes")));
    onChange = applyTheme;
  };

  # }}}

  # {{{ Tmux

  # A rebuild writes the file, but a tmux that already runs keeps the config it
  # read at start, so the status bar stays on the version from before the
  # rebuild. onChange runs only when the file changed.
  home.file.".tmux.conf" = {
    source = "${dotfilesDirectory}/tmux/.tmux.conf";
    onChange = applyTheme;
  };
  home.file.".tmux/plugins/tpm".source = builtins.fetchGit { url = "https://github.com/tmux-plugins/tpm"; };

  # }}}

  # {{{ Git

  home.file.".gitconfig".source = "${dotfilesDirectory}/git/.gitconfig";
  home.file.".gitignore_global".source = "${dotfilesDirectory}/git/.gitignore_global";

  # }}}

  # {{{ Kitty

  home.file.".config/kitty/kitty.conf".source = "${dotfilesDirectory}/kitty/.config/kitty/kitty.conf";
  home.file.".config/kitty/kitty.conf".onChange = reloadKitty;
  home.file.".config/kitty/linux.conf" = (lib.mkIf stdenv.hostPlatform.isLinux {
    source = "${dotfilesDirectory}/kitty/.config/kitty/linux.conf";
    onChange = reloadKitty;
  });
  home.file.".config/kitty/macos.conf" = (lib.mkIf stdenv.hostPlatform.isDarwin {
    source = "${dotfilesDirectory}/kitty/.config/kitty/macos.conf";
    onChange = reloadKitty;
  });
  # The arguments of kitty when open or the Dock starts it.
  home.file.".config/kitty/macos-launch-services-cmdline" = (lib.mkIf stdenv.hostPlatform.isDarwin {
    source = "${dotfilesDirectory}/kitty/.config/kitty/macos-launch-services-cmdline";
  });
  # The app icon. It is icons/whiskers_1024x1024.png from
  # https://github.com/jaredmontoya/whiskers, a fork of
  # https://github.com/igrmk/whiskers. Its shape fills 900 px of the 1024 px,
  # and the shape of a macOS icon (Finder, Slack, Firefox) fills 824 px at
  # +100+100. So it got a transparent border with:
  #
  #   magick whiskers_1024x1024.png -resize 938x938 -gravity center \
  #     -background none -extent 1024x1024 kitty.app.png
  #
  # kitty puts it in the Dock when it starts. kitty cannot put it on its app,
  # because the app runs the kitty of the nix store, which is read-only.
  home.file.".config/kitty/kitty.app.png" = (lib.mkIf stdenv.hostPlatform.isDarwin {
    source = "${dotfilesDirectory}/kitty/.config/kitty/kitty.app.png";
  });
  # Puts the app icon above on the copy of the app, for Finder, Spotlight and
  # the notifications of sh/sh/notify.sh. copyApps puts the icon of kitty back
  # on every switch, so this runs after it. macOS keeps the icon of an app for
  # the mtime of the app, and copyApps sets that to 1970, so touch changes it.
  # Since kitty 0.51, the app also has its icon in Assets.car, and
  # CFBundleIconName in Info.plist names it. macOS takes that icon before
  # kitty.icns, so this removes Assets.car from the copy.
  home.activation.kittyIcon = lib.mkIf stdenv.hostPlatform.isDarwin (lib.hm.dag.entryAfter [ "copyApps" ] ''
    app="$HOME/Applications/Home Manager Apps/kitty.app"
    png="${dotfilesDirectory}/kitty/.config/kitty/kitty.app.png"
    iconset="$(mktemp -d)/kitty.iconset"
    mkdir "$iconset"
    for size in 16 32 128 256 512; do
      /usr/bin/sips -z $size $size "$png" --out "$iconset/icon_''${size}x''${size}.png" > /dev/null
      /usr/bin/sips -z $((size * 2)) $((size * 2)) "$png" --out "$iconset/icon_''${size}x''${size}@2x.png" > /dev/null
    done
    $DRY_RUN_CMD /usr/bin/iconutil -c icns "$iconset" -o "$app/Contents/Resources/kitty.icns"
    $DRY_RUN_CMD rm -f "$app/Contents/Resources/Assets.car"
    $DRY_RUN_CMD touch "$app"
    $DRY_RUN_CMD /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$app"
    rm -r "$(dirname "$iconset")"
  '');

  # }}}

  # {{{ Firefox

  # NOTE: nix installs Firefox only on Linux (see home.packages). The profile
  # directory name is random and different on each machine, so the name of this
  # entry is not its target.
  # user.js is symlinked out of the store, so that a change applies at the next
  # start of Firefox without a rebuild.
  home.file."firefox-user.js" = (lib.mkIf (firefoxProfile != null) {
    target = "${firefoxProfile}/user.js";
    source = config.lib.file.mkOutOfStoreSymlink "${dotfilesDirectory}/firefox/user.js";
  });
  home.file."firefox-userChrome.css" = (lib.mkIf (firefoxProfile != null) {
    target = "${firefoxProfile}/chrome/userChrome.css";
    source = config.lib.file.mkOutOfStoreSymlink "${dotfilesDirectory}/firefox/userChrome.css";
  });
  home.file.".tridactylrc".source = "${dotfilesDirectory}/firefox/.tridactylrc";

  # }}}

  # {{{ Fzf

  home.file.".fzf-bindings.zsh".source = "${dotfilesDirectory}/fzf/.fzf-bindings.zsh";
  home.file.".fzf.zsh".source = "${dotfilesDirectory}/fzf/.fzf.zsh";

  # }}}

  # {{{ Awesome

  home.file.".config/awesome/rc.lua".source = "${dotfilesDirectory}/awesome/.config/awesome/rc.lua";

  # }}}

  # {{{ Hammerspoon

  home.file.".hammerspoon/init.lua".source = "${dotfilesDirectory}/hammerspoon/.hammerspoon/init.lua";

  # }}}

  # {{{ Ripgrep

  home.file.".ripgreprc".source = "${dotfilesDirectory}/ripgrep/.ripgreprc";

  # }}}

  # {{{ Fetch

  home.file.".config/fetch/logos/".source = fetch-logos;

  # }}}

  # {{{ Claude

  # NOTE: settings.json is copied (not symlinked) because `claude plugin install`
  # mutates it, and the read-only nix store path causes EACCES.
  # Upstream issue: anthropics/claude-code#3575
  home.activation.claudeSettings = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    dst="$HOME/.claude/settings.json"
    $DRY_RUN_CMD mkdir -p "$(dirname "$dst")"
    if [ -L "$dst" ]; then
      $DRY_RUN_CMD rm "$dst"
    fi
    $DRY_RUN_CMD install -m 0644 "${dotfilesDirectory}/claude/.claude/settings.json" "$dst"
  '';

  # NOTE: skills are symlinked out of the store, so that a change to a SKILL.md
  # applies in the next session without a rebuild.
  home.file.".claude/skills/commit".source =
    config.lib.file.mkOutOfStoreSymlink "${dotfilesDirectory}/claude/.claude/skills/commit";
  home.file.".claude/skills/handoff".source =
    config.lib.file.mkOutOfStoreSymlink "${dotfilesDirectory}/claude/.claude/skills/handoff";
  home.file.".claude/skills/pickup".source =
    config.lib.file.mkOutOfStoreSymlink "${dotfilesDirectory}/claude/.claude/skills/pickup";
  home.file.".claude/skills/rebase".source =
    config.lib.file.mkOutOfStoreSymlink "${dotfilesDirectory}/claude/.claude/skills/rebase";

  # NOTE: the built-in Concise style and the simple-english plugin style cannot
  # both be active, because outputStyle takes one name. concise-ste merges them.
  home.file.".claude/output-styles/concise-ste.md".source =
    config.lib.file.mkOutOfStoreSymlink "${dotfilesDirectory}/claude/.claude/output-styles/concise-ste.md";

  # claude (nix) is a Bun exe detected as "native" at runtime, so it warns
  # "command not found at ~/.local/bin/claude". Disable that check.
  home.sessionVariables.DISABLE_INSTALLATION_CHECKS = "1";

  # NOTE: the org default model (Sonnet) has override enabled, so it beats the
  # `model` key in settings.json on every launch. ANTHROPIC_MODEL takes
  # precedence over the org default, so it is the only way to pin Opus.
  home.sessionVariables.ANTHROPIC_MODEL = "claude-opus-5-6";

  home.activation.installClaudePlugins = lib.hm.dag.entryAfter [ "claudeSettings" ] ''
    PATH="${claude-code}/bin:${pkgs.git}/bin:${pkgs.openssh}/bin:$PATH"
    if ! ${pkgs.jq}/bin/jq -e '.plugins | has("simple-english@simple-english")' "$HOME/.claude/plugins/installed_plugins.json" >/dev/null 2>&1; then
      $DRY_RUN_CMD claude plugin marketplace add AminBlg/SimpleEnglish || true
      $DRY_RUN_CMD claude plugin install simple-english@simple-english || true
    fi
    if ! ${pkgs.jq}/bin/jq -e '.plugins | has("unslop@heydamir")' "$HOME/.claude/plugins/installed_plugins.json" >/dev/null 2>&1; then
      $DRY_RUN_CMD claude plugin marketplace add heydamir/unslop || true
      $DRY_RUN_CMD claude plugin install unslop@heydamir || true
    fi
  '';

  # }}}

  # {{{ Tunnel

  # NOTE: not systemd.user.services, because its Install.WantedBy enables the
  # unit on every host. systemd takes the unit name from the store file name.
  # home-share in sh/sh/utils.sh adds forwards through the control socket and
  # keeps its list in RuntimeDirectory, which systemd empties on each restart.
  home.file.".config/systemd/user/tunnel.service" = (lib.mkIf stdenv.hostPlatform.isLinux {
    source = "${pkgs.writeTextDir "tunnel.service" ''
      [Unit]
      Description=Reverse SSH tunnel to dagrev.is
      StartLimitIntervalSec=0

      [Service]
      RuntimeDirectory=tunnel
      ExecStart=${pkgs.openssh}/bin/ssh -F none -N -i %h/.ssh/tunnel_ed25519 -o ExitOnForwardFailure=yes -o ServerAliveInterval=30 -o ServerAliveCountMax=3 -o StrictHostKeyChecking=yes -o ControlMaster=yes -o ControlPath=%t/tunnel/control.sock -R 0.0.0.0:2222:localhost:22 tunnel@dagrev.is
      Restart=always
      RestartSec=10

      [Install]
      WantedBy=default.target
    ''}/tunnel.service";
  });

  # }}}

  # {{{ afk

  # See afk/README.md. The units are not systemd.user.services, for the same
  # reason as the tunnel.
  #
  # A tick starts the runs in the background and ends, see tick_command in
  # afk.sh. KillMode=process and AbandonProcessGroup let the runs go on after
  # the tick, and a run then ends at its timeout or at afk stop.
  home.file.".config/systemd/user/afk.service" = (lib.mkIf stdenv.hostPlatform.isLinux {
    source = "${pkgs.writeTextDir "afk.service" ''
      [Unit]
      Description=Start the due afk tasks

      [Service]
      Type=oneshot
      ExecStart=${afk}/bin/afk tick
      KillMode=process
    ''}/afk.service";
  });

  home.file.".config/systemd/user/afk.timer" = (lib.mkIf stdenv.hostPlatform.isLinux {
    source = "${pkgs.writeTextDir "afk.timer" ''
      [Unit]
      Description=Start afk every minute

      [Timer]
      OnCalendar=*:*:00
      # With the default of 1 minute, a tick can come in the next minute.
      AccuracySec=1s

      [Install]
      WantedBy=timers.target
    ''}/afk.timer";
  });

  # On macOS, a launchd agent in place of the units, at the same times as the
  # timer. The path in the profile, and not in the store, so that a switch does
  # not change the agent. The PATH gives the tasks the programs of the profile,
  # of Homebrew and of /usr/local/bin. /usr/local/bin also has
  # docker-credential-desktop, which docker starts when it pulls an image. The
  # output of a tick goes to the log of each task, so the agent logs only
  # errors.
  launchd.agents.afk = lib.mkIf stdenv.hostPlatform.isDarwin {
    enable = true;
    config = {
      ProgramArguments = [ "${homeDirectory}/.nix-profile/bin/afk" "tick" ];
      StartCalendarInterval = lib.genList (minute: { Minute = minute; }) 60;
      AbandonProcessGroup = true;
      EnvironmentVariables.PATH = "${homeDirectory}/.nix-profile/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin";
      StandardErrorPath = "${homeDirectory}/Library/Logs/afk.log";
    };
  };

  # }}}

  # {{{ notify-queue

  # Shows the notifications that sh/sh/notify-queue.sh add queues, for example
  # from an afk task. launchd starts send while the queue is not empty,
  # and it needs the directory.
  home.activation.notifyQueue = lib.mkIf stdenv.hostPlatform.isDarwin (lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    $DRY_RUN_CMD mkdir -p "${homeDirectory}/.local/state/notify-queue"
  '');

  launchd.agents.notify-queue = lib.mkIf stdenv.hostPlatform.isDarwin {
    enable = true;
    config = {
      ProgramArguments = [ "${homeDirectory}/sh/notify-queue.sh" "send" ];
      QueueDirectories = [ "${homeDirectory}/.local/state/notify-queue" ];
      # The alerter of a notification waits for the click after send ends, and
      # launchd stops it with send without this.
      AbandonProcessGroup = true;
      # jq from the profile, and alerter from Homebrew.
      EnvironmentVariables.PATH = "${homeDirectory}/.nix-profile/bin:/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin";
      StandardOutPath = "${homeDirectory}/Library/Logs/notify-queue.log";
      StandardErrorPath = "${homeDirectory}/Library/Logs/notify-queue.log";
    };
  };

  # }}}
}
