// pdf.js as one classic script: library plus worker code on the main thread
// ("fake worker"), so nothing else has to load from the app's assets.
import * as pdfjsLib from 'pdfjs-dist/legacy/build/pdf.min.mjs';
import * as worker from 'pdfjs-dist/legacy/build/pdf.worker.min.mjs';
globalThis.pdfjsWorker = worker;
globalThis.pdfjsLib = pdfjsLib;
