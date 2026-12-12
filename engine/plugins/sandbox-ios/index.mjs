// ctx.sandbox for iOS. There is no OS-level runner (no Seatbelt, bwrap or
// Landlock) inside an app. The interpreter's filesystem is the fence: confine() prefixes
// the argv with a marker naming the writable roots, and subprocess-ios runs
// the command over a read-only view of the filesystem with only those roots
// mounted writable. Unfenced runtimes are refused. Networking remains unrestricted.
import { SandboxProvider, writableRoots } from '@deepseek-ai/dsh-sandbox';
import { CONFINE, RUNTIME_DENIAL } from '../../runtime/confinement.mjs';

export { CONFINE };

export class IosSandboxProvider extends SandboxProvider {
  async confine(argv, policy) {
    const roots = writableRoots(policy);
    return {
      argv: [CONFINE, ...roots.flatMap((root) => ['--write', root]), '--', ...argv],
      enforcement: 'partial',
      denialSignatures: ['EROFS: read-only file system', RUNTIME_DENIAL],
      runnerFailureRules: [],
    };
  }
}

export default IosSandboxProvider;
