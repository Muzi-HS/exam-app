import { TopicsManager } from "@/components/mindmap/topics-manager";

export default function Page() {
  return (
    <div className="flex flex-col gap-4">
      <div>
        <h2 className="text-lg font-semibold text-text-primary">수학교육 마인드맵</h2>
        <p className="mt-1 text-sm text-text-secondary">
          주제를 선택한 뒤 가지를 펼쳐 개념과 중요도를 확인하세요.
        </p>
      </div>
      <TopicsManager domain="math_education" />
    </div>
  );
}
