import './theme/tokens.css';
import './theme/global.css';
import { createRoot } from 'react-dom/client';
import { ThemeProvider } from './theme/ThemeProvider';
import { MainWindow } from './shell/MainWindow';

createRoot(document.getElementById('root')!).render(<ThemeProvider><MainWindow /></ThemeProvider>);
