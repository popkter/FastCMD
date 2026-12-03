/// <reference types="vitest/jsdom" />
import '@testing-library/jest-dom/vitest';
import { vi } from 'vitest';

// Use the test origin's Storage, including on Node versions with a native localStorage.
vi.stubGlobal('localStorage', jsdom.window.localStorage);
import { cleanup } from '@testing-library/react';
import { afterEach } from 'vitest';
afterEach(cleanup);

HTMLDialogElement.prototype.showModal ??= function () { this.open = true; };
HTMLDialogElement.prototype.close ??= function () { this.open = false; };
