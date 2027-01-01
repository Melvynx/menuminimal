const toggle = document.querySelector("#toggle");
const lower = document.querySelector("#lower");
const active = document.querySelector("#active");
const hint = document.querySelector(".hint");
const clock = document.querySelector("time");
const format = new Intl.DateTimeFormat("fr-FR", {
  weekday: "short",
  day: "numeric",
  month: "short",
  hour: "2-digit",
  minute: "2-digit",
});
function updateTime() {
  const now = new Date();
  const label = format.format(now).replace(" à ", " ");
  clock.textContent = label[0].toUpperCase() + label.slice(1);
  clock.dateTime = now.toISOString();
}
updateTime();
setInterval(updateTime, 15000);
function show(open, choice) {
  active.replaceChildren();
  active.hidden = !choice;
  if (choice) active.append(choice.firstElementChild.cloneNode());
  toggle.setAttribute("aria-expanded", String(open));
  lower.inert = !open;
  lower.classList.toggle("collapsed", !open);
  hint.textContent = open
    ? "Clique sur une icône pour essayer"
    : choice
      ? choice.ariaLabel + " dans la barre. Clique sur « … » pour revenir."
      : "Clique sur « … » pour voir les autres icônes";
}
toggle.addEventListener("click", () => show(lower.inert));
lower.querySelectorAll("button").forEach((button) => {
  button.addEventListener("click", () => {
    show(false, button);
    toggle.focus({ preventScroll: true });
  });
});
document.querySelector(".demo").addEventListener("keydown", (e) => {
  if (e.key === "Escape") {
    show(false);
    toggle.focus({ preventScroll: true });
  }
});
