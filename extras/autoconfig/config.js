// Classic Firefox extras: collapse the expand-on-hover sidebar when the pointer leaves the window.
//
// Why: Firefox collapses the launcher only when it sees a mouse coordinate outside the launcher
// rect. The launcher is flush with the window edge, so on Wayland (no coordinates on pointer
// leave) a fast exit toward another monitor leaves the last sample inside the rect and the
// sidebar stays expanded (Bugzilla 1985692). This feeds Firefox's own tracker an "outside"
// sample when the pointer leaves the window, so its normal guards (popup open, animation,
// Escape) still apply.
//
// Opt-in, runs privileged at startup. Read it before installing. See README.md.
try {
  const OBS = "browser-delayed-startup-finished";
  const attach = win => {
    if (win.__classicFxLeaveFix) {
      return;
    }
    win.__classicFxLeaveFix = true;
    const leave = e => {
      try {
        // relatedTarget is null when the pointer leaves the window.
        if (e.type === "mouseout" && e.relatedTarget) {
          return;
        }
        const sc = win.SidebarController;
        const mpt = win.MousePosTracker;
        if (!sc || !mpt || sc.sidebarRevampVisibility !== "expand-on-hover") {
          return;
        }
        mpt._x = -1;
        mpt._y = -1;
        mpt._listeners.forEach(l => mpt._callListener(l));
      } catch (ex) {
        console.error("classic-firefox autoconfig:", ex);
      }
    };
    win.addEventListener("mouseout", leave, true);
    win.document.documentElement.addEventListener("mouseleave", leave);
  };
  Services.obs.addObserver(function observer(subject, topic) {
    if (topic === OBS) {
      attach(subject);
    }
  }, OBS);
} catch (ex) {
  console.error("classic-firefox autoconfig:", ex);
}
