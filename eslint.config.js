import js from '@eslint/js';
import globals from 'globals';

export default [
  {
    ignores: ['dist/**', 'node_modules/**'],
  },
  js.configs.recommended,
  {
    files: ['**/*.js', '**/*.mjs'],
    languageOptions: {
      ecmaVersion: 'latest',
      sourceType: 'module',
      globals: {
        ...globals.browser,
        ...globals.node,
        Chart: 'readonly',
        ExcelJS: 'readonly',
        jspdf: 'readonly',
        XLSX: 'readonly',
      },
    },
    rules: {
      'no-unused-vars': ['error', { argsIgnorePattern: '^_', varsIgnorePattern: '^_' }],
    },
  },
  {
    files: ['script.js', 'staffing.js'],
    rules: {
      // The legacy Production snapshot has seven known pre-toolchain findings.
      // Keep every other recommended rule active and prevent new code from
      // inheriting this narrow debt waiver.
      'no-unused-vars': 'off',
      'no-useless-assignment': 'off',
    },
  },
];
