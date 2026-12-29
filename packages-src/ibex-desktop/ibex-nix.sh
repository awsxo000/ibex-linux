# Ambiente Nix/Flatpak do Ibex (shells e sessão Plasma).
export ENV="$HOME/.profile"
export NIX_PATH="$HOME/.nix-defexpr/channels${NIX_PATH:+:$NIX_PATH}"

if [ -r /nix/var/nix/profiles/default/etc/profile.d/nix-daemon.sh ]; then
  . /nix/var/nix/profiles/default/etc/profile.d/nix-daemon.sh
fi

for hm_vars in \
  "$HOME/.local/state/nix/profiles/profile/etc/profile.d/hm-session-vars.sh" \
  "$HOME/.local/state/nix/profiles/home-manager/etc/profile.d/hm-session-vars.sh"; do
  if [ -r "$hm_vars" ]; then
    . "$hm_vars"
  fi
done

case ":$PATH:" in
  *":$HOME/.local/state/nix/profiles/home-manager/home-path/bin:"*) ;;
  *) export PATH="$HOME/.local/state/nix/profiles/profile/bin:$HOME/.local/state/nix/profiles/home-manager/home-path/bin:$PATH" ;;
esac
export XDG_DATA_DIRS="$HOME/.local/state/nix/profiles/home-manager/home-path/share:$HOME/.local/share/flatpak/exports/share:/var/lib/flatpak/exports/share:/usr/local/share:/usr/share"
