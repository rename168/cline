/**
 * Shared mutable state for carrying a model request summary from the
 * beforeModel hook to the usage event handler in the CLI.
 *
 * Module-level (not instance-level) is fine because the CLI runs one
 * session at a time sequentially.
 */

let _summary: string | undefined

export function setPendingRequestSummary(summary: string): void {
	_summary = summary
}

export function consumePendingRequestSummary(): string | undefined {
	const s = _summary
	_summary = undefined
	return s
}
