import fs from 'node:fs';

/** Keep the active log and one previous file, each at most five MiB. */
export function openEngineLog(file, limit = 5 * 1024 * 1024) {
  const previous = file + '.1';
  const open = () => fs.openSync(file, 'a+', 0o600);
  let fd = open();
  let size = fs.fstatSync(fd).size;
  if (size > limit) {
    // An older build could append indefinitely. Retain its most recent bytes.
    const tail = Buffer.alloc(limit);
    const count = fs.readSync(fd, tail, 0, limit, size - limit);
    fs.writeFileSync(previous, tail.subarray(0, count), { mode: 0o600 });
    fs.ftruncateSync(fd, 0);
    size = 0;
  }
  return {
    write(text) {
      const data = Buffer.from(text);
      for (let at = 0; at < data.length;) {
        if (size === limit) {
          fs.closeSync(fd);
          fs.renameSync(file, previous);
          fd = open();
          size = 0;
        }
        const end = Math.min(data.length, at + limit - size);
        fs.writeFileSync(fd, data.subarray(at, end));
        size += end - at;
        at = end;
      }
    },
    close() { fs.closeSync(fd); },
  };
}
