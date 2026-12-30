// Makes the scrypt hash for a gateway account's new password, for a password reset by the
// operator. The password is typed twice without being shown, or read once from standard input when
// that is not a terminal; it is never taken from the command line, so it stays out of the shell
// history and the process list. Only the hash is printed, on standard output; it goes into the
// account's `passwordHash` in the gateway config file. See PRIVATE_STAGING.md, "Reset a password".
//
//   node server/gateway-password-hash.ts
import { hashGatewayPassword } from './gateway-password-verifier.ts'

// Asks for the password twice and hashes it; refuses two different entries, or one the gateway
// would not accept, without saying what was typed.
export async function hashFromPrompts(ask: (question: string) => Promise<string>): Promise<string> {
  const first = await ask('New password: ')
  const second = await ask('Again: ')
  if (first !== second) throw new Error('the two entries differ')
  return hashGatewayPassword(first)
}

// One line from the terminal, not echoed. Ctrl-C ends the program.
function askHidden(question: string): Promise<string> {
  const input = process.stdin
  process.stderr.write(question)
  return new Promise((resolve) => {
    let line = ''
    input.setRawMode(true)
    input.resume()
    input.setEncoding('utf8')
    const onData = (chunk: string) => {
      for (const char of chunk) {
        if (char === '\u0003') {
          input.setRawMode(false)
          process.stderr.write('\n')
          process.exit(130)
        } else if (char === '\r' || char === '\n') {
          input.setRawMode(false)
          input.pause()
          input.off('data', onData)
          process.stderr.write('\n')
          resolve(line)
          return
        } else if (char === '\u007f' || char === '\b') {
          line = line.slice(0, -1)
        } else {
          line += char
        }
      }
    }
    input.on('data', onData)
  })
}

// The whole of standard input, without its final line break, for use from a script.
async function readPiped(): Promise<string> {
  const chunks: Buffer[] = []
  for await (const chunk of process.stdin) chunks.push(Buffer.from(chunk as Uint8Array))
  return Buffer.concat(chunks)
    .toString('utf8')
    .replace(/\r?\n$/, '')
}

async function main(): Promise<void> {
  if (process.argv.length > 2) {
    throw new Error('no arguments: the password is asked for, never passed on the command line')
  }
  const hash = process.stdin.isTTY
    ? await hashFromPrompts(askHidden)
    : await hashGatewayPassword(await readPiped())
  process.stdout.write(`${hash}\n`)
}

if (import.meta.url === `file://${process.argv[1]}`) {
  main().catch((error: unknown) => {
    process.stderr.write(
      `password hash failed: ${error instanceof Error ? error.message : 'unknown error'}\n`,
    )
    process.exitCode = 1
  })
}
