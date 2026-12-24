const command = 'brew install --cask gilador/tap/gas';
const copyButtons = document.querySelectorAll('.copy');
let timer;

function label(text) {
  copyButtons.forEach((button) => { button.textContent = text; });
}

copyButtons.forEach((button) => {
  button.addEventListener('click', () => {
    try {
      navigator.clipboard.writeText(command).catch(() => {});
    } catch (error) {}
    label('Copied');
    clearTimeout(timer);
    timer = setTimeout(() => label('Copy'), 1600);
  });
});

const osButtons = document.querySelectorAll('.switch button');

function pick(os) {
  osButtons.forEach((button) => {
    const active = button.dataset.os === os;
    button.setAttribute('aria-pressed', String(active));
    document.getElementById(button.getAttribute('aria-controls')).hidden = !active;
  });
}

osButtons.forEach((button) => {
  button.addEventListener('click', () => pick(button.dataset.os));
});

if (osButtons.length) pick('mac');
