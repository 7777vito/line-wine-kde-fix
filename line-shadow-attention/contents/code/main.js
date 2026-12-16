// LINE under Wine draws its window shadow with 8 thin, untitled windows.
// After line_strip_fixer makes them managed, KWin flags them "demands
// attention" every time they are shown, which turns LINE's taskbar entry
// orange. Clear the flag on those windows only; the real LINE window keeps
// its normal notification behaviour.
const THIN_PX = 32;

function isLineShadow(w) {
    return w && w.resourceClass === "line.exe" &&
           w.caption.trim() === "" &&
           (w.width <= THIN_PX || w.height <= THIN_PX);
}

function clear(w) {
    if (isLineShadow(w) && w.demandsAttention) w.demandsAttention = false;
}

function watch(w) {
    if (!w || w.resourceClass !== "line.exe") return;
    w.demandsAttentionChanged.connect(() => clear(w));
    clear(w);
}

workspace.windowList().forEach(watch);
workspace.windowAdded.connect(watch);
