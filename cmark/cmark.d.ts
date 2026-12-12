/** Return HTML verbatim, or undefined to use the built-in renderer. */
export interface Hooks {
  /** 0 = inline, 1 = display. */
  math?(source: string, kind: 0 | 1): string | undefined;
  code_block?(source: string, info: string): string | undefined;
  /** 0 = inline, 1 = block. */
  raw_html?(source: string, kind: 0 | 1): string | undefined;
}

export function render(markdown: string, hooks?: Hooks): string;
