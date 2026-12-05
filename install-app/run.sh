install_apps() {
    local app
    local found=0

    cd "$SELF_DIR"
    echo "==> Installing preinstalled applications..."

    for app in install-app/*.sh; do
        [ -e "$app" ] || continue
        found=1
        echo "==> Running ${app}"
        sh "$app"
    done

    [ "$found" -eq 1 ] || echo "==> No scripts under install-app/"
    echo "==> All applications installed."
}