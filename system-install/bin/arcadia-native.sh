rom_path="$1" runtime_dir="$2" name="$3" language="$4"

if [[ ! -d "$runtime_dir" ]]; then
    mkdir -p "$runtime_dir"
    7zz x "$rom_path" -o"$runtime_dir" || { rm -rf "$runtime_dir"; exit 1; }
fi

find "$runtime_dir" -type d -name steam_settings -print0 |
while IFS= read -r -d '' steam_settings_dir; do
    echo "$language" > "$steam_settings_dir/force_language.txt"
    echo "$name" > "$steam_settings_dir/force_account_name.txt"
done

cat > "$runtime_dir/CODEPUNKS.ini" <<EOF
[Settings]
AccountId=c0d3c0d3-c0d3-c0d3-c0d3-c0d3c0d3c0d3
UserName=$name
Language=$language
Offline=1
EOF

cd "$runtime_dir" || exit 1
rom_file="$(basename "$rom_path")"
exe_path="$(readlink -f "./${rom_file%.*}.exe")"
exec gamescope -f -W 1920 -H 1080 -- mangohud umu-run "$exe_path"
