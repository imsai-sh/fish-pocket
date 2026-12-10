// The host passes writable roots outside the command. An empty list is read-only;
// only the absence of the marker selects an unrestricted execution path.
export const CONFINE = '/bin/dsh-ios-confine';
export const RUNTIME_DENIAL = 'iOS file sandbox:';

export function commandPolicy(argv) {
  if (argv[0] !== CONFINE) return { argv, writable: undefined };
  const writable = [];
  let i = 1;
  while (argv[i] === '--write' && typeof argv[i + 1] === 'string' && argv[i + 1].startsWith('/')) {
    writable.push(argv[i + 1]);
    i += 2;
  }
  if (argv[i] !== '--' || !argv[i + 1] || argv[i + 1] === CONFINE) throw new Error('invalid iOS sandbox command');
  return { argv: argv.slice(i + 1), writable };
}

/** DSH recognizes the same denial in a direct process and in a command inside an interpreted shell. */
export function runtimeDenied(name) {
  return { exitCode: 126, stdout: '', stderr: `${RUNTIME_DENIAL} ${name} requires full access because this runtime cannot enforce writable roots.\n` };
}
