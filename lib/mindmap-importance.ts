import type { MindmapImportance } from "@/types/database";

export const importanceGrades: Record<MindmapImportance, string> = {
  A: "A",
  B: "B",
  C: "C",
  "D 기출": "D",
  "D 미기출": "E",
};

export const importanceLabels: Record<MindmapImportance, string> = {
  A: "A · 최다 빈출",
  B: "B · 빈출",
  C: "C · 빈출",
  "D 기출": "D · 기출",
  "D 미기출": "E · 미기출",
};

const blue = "border-blue-400 bg-blue-50 text-blue-900 dark:bg-blue-950 dark:text-blue-100";
export const importanceColors: Record<MindmapImportance, string> = {
  A: "border-red-400 bg-red-50 text-red-900 dark:bg-red-950 dark:text-red-100",
  B: "border-yellow-400 bg-yellow-50 text-yellow-900 dark:bg-yellow-950 dark:text-yellow-100",
  C: "border-green-400 bg-green-50 text-green-900 dark:bg-green-950 dark:text-green-100",
  "D 기출": blue,
  "D 미기출": "border-violet-400 bg-violet-50 text-violet-900 dark:bg-violet-950 dark:text-violet-100",
};
