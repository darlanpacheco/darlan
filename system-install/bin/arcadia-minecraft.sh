mode="$1" archive="$2" dir="$3" user="$4"
shift 4
keep=("$@")
marker="$dir/.arcadia"

version() {
    local jar
    jar="$(ls "$dir"/vanilla-*.jar 2>/dev/null | head -n1)"
    [[ -n "$jar" ]] || return 1
    jar="$(basename "$jar")"
    jar="${jar#vanilla-}"
    echo "${jar%.jar}"
}

launch() {
    local ver index libs cp main extra
    ver="$(version)" || { echo "No Minecraft installed in $dir"; exit 1; }
    index="$(basename "$(ls "$dir"/assets/indexes/*.json | head -n1)" .json)"
    libs="$(find "$dir/libraries" -name '*.jar' | tr '\n' ':')"
    cp="$dir/vanilla-$ver.jar:$libs"
    main="net.minecraft.client.main.Main"
    extra=(--version "$ver")
    if [[ "$mode" == modpack ]]; then
        main="net.fabricmc.loader.impl.launch.knot.KnotClient"
        extra=()
    fi
    cd "$dir" || exit 1
    exec java -Xmx2G -Xms2G -cp "$cp" "$main" --username "$user" --gameDir "$dir" \
        --assetsDir "$dir/assets" --assetIndex "$index" --uuid 0 --accessToken 0 \
        --userType legacy --fullscreen "${extra[@]}"
}

install_minecraft() {
    case "$dir" in "$HOME"/?*) ;; *) echo "Refusing to touch $dir"; exit 1;; esac
    mkdir -p "$dir"
    local args=() k
    for k in "${keep[@]}"; do args+=(! -name "$k"); done
    find "$dir" -mindepth 1 -maxdepth 1 "${args[@]}" -exec rm -rf {} + || exit 1
    7zz x -y "$archive" -o"$dir" >/dev/null || exit 1
    echo "$archive" > "$marker"
    local s
    for s in "$(dirname "$archive")"/*.mcconfig; do
        [[ -e "$s" ]] && apply_settings "$s"
    done
    echo "Installed $(basename "$archive"). Run it again to play."
}

apply_settings() {
    7zz x -y "$1" -o"$dir" >/dev/null || exit 1
    echo "Applied $(basename "$1")"
}

install_modpack() {
    local ver tmp root
    ver="$(version)" || { echo "Install a .minecraft first"; exit 1; }
    tmp="$(mktemp -d)"
    trap 'rm -rf "$tmp"' EXIT
    7zz x -y "$archive" -o"$tmp" >/dev/null || exit 1
    rm -rf "$tmp/.git"
    root="$tmp"
    if [[ ! -d "$tmp/mods" && ! -d "$tmp/config" ]]; then
        root="$(find "$tmp" -mindepth 1 -maxdepth 1 -type d | head -n1)"
        if [[ "$(basename "$root")" != "$ver" ]]; then
            echo "Modpack is for $(basename "$root"), installed Minecraft is $ver"; exit 1
        fi
    fi
    cp -a "$root"/. "$dir"/
    echo "$archive" >> "$marker"
    echo "Installed $(basename "$archive"). Run it again to play."
}

install_fabric() {
    local ver want
    ver="$(version)" || { echo "Install a .minecraft first"; exit 1; }
    want="$(basename "$archive" .fabric)"
    want="${want#fabric-}"
    if [[ "$want" != "$ver" ]]; then
        echo "This Fabric is for Minecraft $want, installed is $ver"; exit 1
    fi
    java -jar "$archive" client -dir "$dir" -mcversion "$ver" -noprofile || exit 1
    echo "Fabric installed on Minecraft $ver."
}

if [[ "$mode" == fabric ]]; then
    install_fabric
elif [[ "$mode" == settings ]]; then
    mkdir -p "$dir"
    apply_settings "$archive"
elif [[ -f "$marker" ]] && grep -qxF "$archive" "$marker"; then
    launch
elif [[ "$mode" == modpack ]]; then
    install_modpack
else
    install_minecraft
fi
