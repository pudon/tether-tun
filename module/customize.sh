# Ensure all module scripts are executable (inotifyd invokes hook.sh directly)
set_perm "$MODPATH/common.sh" 0 0 0755
set_perm "$MODPATH/hook.sh" 0 0 0755
set_perm "$MODPATH/service.sh" 0 0 0755
set_perm "$MODPATH/action.sh" 0 0 0755
set_perm "$MODPATH/uninstall.sh" 0 0 0755
