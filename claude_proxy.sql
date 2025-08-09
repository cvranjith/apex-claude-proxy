create or replace PACKAGE claude_proxy AS
  FUNCTION chat_completions(p_body CLOB) RETURN CLOB;
END;
/

create or replace PACKAGE BODY claude_proxy AS
  FUNCTION get_cred(p_static_id VARCHAR2) RETURN VARCHAR2 IS
  BEGIN
    RETURN '####YOUR_API_KEY#####(Eg:sk-ant-api03-xxxx)';
  END;

  -----------------------------------------------------------------------------
  -- Main translator
  -----------------------------------------------------------------------------
  FUNCTION chat_completions_int(p_body CLOB) RETURN CLOB IS
    -- Parse OpenAI-style input
    in_root       JSON_OBJECT_T := JSON_OBJECT_T.PARSE(p_body);
    in_model      VARCHAR2(4000) := in_root.get_string('model');
    in_max_tokens NUMBER;
    in_msgs       JSON_ARRAY_T;
    in_temp       NUMBER;

    -- Build Anthropic body
    a_root   JSON_OBJECT_T := JSON_OBJECT_T();
    a_msgs   JSON_ARRAY_T  := JSON_ARRAY_T();
    a_system CLOB;

    -- HTTP
    l_resp_clob CLOB;
    l_api_key   VARCHAR2(4000) := get_cred('ANTHROPIC_KEY');
    l_url       VARCHAR2(2000) := 'https://api.anthropic.com/v1/messages';

  BEGIN
    BEGIN in_max_tokens := in_root.get_Number('max_tokens'); EXCEPTION WHEN OTHERS THEN in_max_tokens := null; END;
    BEGIN in_temp := in_root.get_Number('temperature'); EXCEPTION WHEN OTHERS THEN in_temp := null; END;

    -- Messages (OpenAI -> Anthropic)
    in_msgs := in_root.get_array('messages');
    FOR i IN 0 .. in_msgs.get_size-1 LOOP
      DECLARE
        m         JSON_OBJECT_T := TREAT(in_msgs.get(i) AS JSON_OBJECT_T);
        l_role    VARCHAR2(30)  := m.get_string('role');
        -- content may be string or array; APEX GenAI DA usually sends string
        l_content_el JSON_ELEMENT_T := m.get('content');
        l_text    CLOB;
      BEGIN

        l_text := l_content_el.to_clob();

        IF l_role = 'system' THEN
          IF a_system IS NULL THEN a_system := l_text; ELSE a_system := a_system || CHR(10) || l_text; END IF;
        ELSE
          -- Anthropic expects: {role: user/assistant, content:[{type:"text","text": "..."}]}
          DECLARE
            one JSON_OBJECT_T := JSON_OBJECT_T();
            cnt JSON_ARRAY_T  := JSON_ARRAY_T();
            txt JSON_OBJECT_T := JSON_OBJECT_T();
          BEGIN
            one.put('role', l_role); -- user/assistant (tool roles ignored in this minimal proxy)
            txt.put('type','text');
            txt.put('text', l_text);
            cnt.append(txt);
            one.put('content', cnt);
            a_msgs.append(one);
          END;
        END IF;
      END;
    END LOOP;

    -- Build Anthropic request
    a_root.put('model', in_model);                    -- e.g., "claude-3-5-sonnet-20240620"
    a_root.put('max_tokens', nvl(in_max_tokens,1024));   -- OpenAI max_tokens -> Anthropic
    IF a_system IS NOT NULL THEN a_root.put('system', a_system); END IF;
    a_root.put('messages', a_msgs);
    IF in_temp IS NOT NULL THEN
      -- optional: pass temperature through if provided
      a_root.put('temperature', in_temp);
    END IF;
    APEX_WEB_SERVICE.CLEAR_REQUEST_HEADERS;
    apex_web_service.set_request_headers(
        p_name_01        => 'Content-Type',
        p_value_01       => 'application/json',
        p_name_02        => 'x-api-key',
        p_value_02       => l_api_key,
        p_name_03        => 'anthropic-version',
        p_value_03       => '2023-06-01',
        p_reset          => false,
        p_skip_if_exists => true );

    --dbg ('anth req=>'||a_root.to_clob());

    l_resp_clob := APEX_WEB_SERVICE.MAKE_REST_REQUEST(
      p_url         => l_url,
      p_http_method => 'POST',
      p_body        => a_root.to_clob()
    );

    --dbg ('anth resp=>'||l_resp_clob);
    -- Parse Anthropic response and map to OpenAI-style
    DECLARE
      r_root JSON_OBJECT_T := JSON_OBJECT_T.PARSE(l_resp_clob);
      r_id   VARCHAR2(4000);
      r_txt  CLOB;
      cnt    JSON_ARRAY_T;
      first  JSON_OBJECT_T;
    BEGIN
      r_id := r_root.get_string('id');
      cnt  := r_root.get_array('content');
      IF cnt.get_size > 0 THEN
        first := TREAT(cnt.get(0) AS JSON_OBJECT_T);
        r_txt := first.get_string('text');
      END IF;

      -- Build OpenAI-shaped response
      DECLARE
        out_root   JSON_OBJECT_T := JSON_OBJECT_T();
        choices    JSON_ARRAY_T  := JSON_ARRAY_T();
        choice     JSON_OBJECT_T := JSON_OBJECT_T();
        message    JSON_OBJECT_T := JSON_OBJECT_T();
        usage_obj  JSON_OBJECT_T := JSON_OBJECT_T();
      BEGIN
        out_root.put('id', NVL(r_id,'chatcmpl-proxy'));
        out_root.put('object','chat.completion');

        message.put('role','assistant');
        message.put('content', NVL(r_txt,''));

        choice.put('index', 0);
        choice.put('message', message);
        choice.put('finish_reason', 'stop');
        choices.append(choice);

        out_root.put('choices', choices);

        out_root.put('model', in_model);

        RETURN out_root.to_clob();
      END;
    END;
  EXCEPTION
    WHEN OTHERS THEN
      DECLARE
        e_root JSON_OBJECT_T := JSON_OBJECT_T();
        e_obj  JSON_OBJECT_T := JSON_OBJECT_T();
      BEGIN
        e_obj.put('message', SQLERRM||'--'||dbms_utility.format_error_backtrace );
        e_obj.put('type', 'proxy_error');
        e_root.put('error', e_obj);
        RETURN e_root.to_clob();
      END;
  END chat_completions_int;
  
  FUNCTION chat_completions(p_body CLOB) RETURN CLOB IS
  c clob;
  begin
  --dbg('request=>'||p_body);
  c:= chat_completions_int(p_body);
  --dbg ('resp=>'||c);
  return c;
  EXCEPTION
    WHEN OTHERS THEN
      DECLARE
        e_root JSON_OBJECT_T := JSON_OBJECT_T();
        e_obj  JSON_OBJECT_T := JSON_OBJECT_T();
      BEGIN
        e_obj.put('message', SQLERRM||'--'||dbms_utility.format_error_backtrace );
        e_obj.put('type', 'proxy_error');
        e_root.put('error', e_obj);
        RETURN e_root.to_clob();
      END;
  end;
END;
/
