"""AI 상담 연결 확인: 대화 모델(도구 호출)과 임베딩 모델을 한 번씩 불러 본다. 회차 데이터는 보내지 않는다.

    docker compose -p demold_public run --rm --no-deps backend python -m scripts.check_ai

둘 다 되면 종료 코드 0. 실패하면 서버가 돌려준 오류를 보여 준다 (배포 이름·키·주소를 고칠 때 참고).
"""
import sys

from app import agent, embedding


def detail(e: BaseException) -> str:
    """원래 오류(HTTPError)의 본문까지 붙인 설명."""
    cause = e.__cause__
    body = cause.read().decode("utf-8", "replace")[:500] if hasattr(cause, "read") else (str(cause) if cause else "")
    return f"{e} {body}".strip()


def main() -> int:
    ok = True
    try:
        msg = None
        for ev in agent.call_llm_stream([{"role": "system", "content": agent.system_prompt()},
                                         {"role": "user", "content": "타설 회차 목록을 도구로 조회해 줘."}]):
            msg = ev.get("message") or msg
        if msg and msg.get("tool_calls"):
            print(f"[정상] 대화 모델 {agent.LLM_MODEL}: 도구 호출 {msg['tool_calls'][0]['function']['name']}")
        else:
            ok = False
            print(f"[실패] 대화 모델 {agent.LLM_MODEL}: 답은 왔지만 도구를 부르지 않았습니다. 도구 호출을 지원하는 모델이 필요합니다.")
    except agent.AgentError as e:
        ok = False
        print(f"[실패] 대화 모델 {agent.LLM_MODEL}: {detail(e)}")
    try:
        print(f"[정상] 임베딩 모델 {embedding.MODEL}: {len(embedding.embed_query('거푸집 해체'))}차원")
    except embedding.EmbeddingError as e:
        ok = False
        print(f"[실패] 임베딩 모델 {embedding.MODEL}: {detail(e)}")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
