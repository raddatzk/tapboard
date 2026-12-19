// Starts a 25-minute Pomodoro, or shows how much of it is left.
// tapboard.state survives between runs; a notification comes from a background shell command,
// because scripts themselves may only run for half a second.
const minutes = 25
const now = Date.now()
const running = tapboard.state.pomodoro
if (running && now < running.ends) {
  const left = Math.ceil((running.ends - now) / 60000)
  tapboard.hud(left + " min left", "timer")
  tapboard.haptic("tick")
} else {
  tapboard.state.pomodoro = { ends: now + minutes * 60000 }
  // The marker in the command lets the long press find and stop it.
  tapboard.run({ shell: "(exec -a tapboard-pomodoro sleep " + minutes * 60 + ") && osascript -e 'display notification \"Time for a break\" with title \"Pomodoro\" sound name \"Glass\"' &" })
  tapboard.hud("Pomodoro: " + minutes + " min", "timer")
  tapboard.haptic("strong")
}
