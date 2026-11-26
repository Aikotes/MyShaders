#include "reshade.fxh"

// === ТЕКСТУРЫ И СЭМПЛЕРЫ ===
texture2D PhaseFlag      { Width = 1; Height = 1; Format = R8; };
texture2D PhaseFlagTemp  { Width = 1; Height = 1; Format = R8; };
sampler2D PhaseSampler   { Texture = PhaseFlag; };
sampler2D PhaseTempSampler { Texture = PhaseFlagTemp; };

texture2D sourceTexture : COLOR;
sampler2D sourceSampler { Texture = sourceTexture; };

// Буферы послесвечения (история фосфора)
texture2D AccumA { Width = BUFFER_WIDTH; Height = BUFFER_HEIGHT; Format = RGBA16F; };
texture2D AccumB { Width = BUFFER_WIDTH; Height = BUFFER_HEIGHT; Format = RGBA16F; };
sampler2D AccumASampler { Texture = AccumA; };
sampler2D AccumBSampler { Texture = AccumB; };

// Временные буферы для промежуточной обработки полей
texture2D tmpA { Width = BUFFER_WIDTH; Height = BUFFER_HEIGHT; Format = RGBA16F; };
texture2D tmpB { Width = BUFFER_WIDTH; Height = BUFFER_HEIGHT; Format = RGBA16F; };
sampler2D tmpASampler { Texture = tmpA; };
sampler2D tmpBSampler { Texture = tmpB; };

// === ПАРАМЕТРЫ ТЕНЕВОЙ МАСКИ И ПОСЛЕСВЕЧЕНИЯ ===
uniform float pre_boost <
    ui_label = "Предусиление яркости";
    ui_tooltip = "Усиление яркости до ослабления маской";
    ui_type = "slider";
    ui_min = 1.0;
    ui_max = 3.0;
    ui_step = 0.1;
> = 2.0;

uniform float mask_step <
    ui_label = "Шаг маски";
    ui_tooltip = "Расстояние между точками триады (в пикселях)";
    ui_type = "slider";
    ui_min = 0.5;
    ui_max = 3.0;
    ui_step = 0.1;
> = 0.5;

// intra_blur УДАЛЁН по запросу
// uniform float intra_blur < ... > = 0.0;

uniform float inter_blur <
    ui_label = "Межпиксельное размытие (2-Level Graph PSF)";
    ui_tooltip = "Сила топологически корректного двухуровневого межпиксельного размытия, взвешенного по PSF фосфора";
    ui_type = "slider";
    ui_min = 0.0;
    ui_max = 2.0;
    ui_step = 0.01;
> = 2.0;

uniform float mask_brightness_loss <
    ui_label = "Потери в маске";
    ui_tooltip = "Коэффициент потерь яркости в теневой маске (применяется ко всему цвету)";
    ui_type = "slider";
    ui_min = 0.5;
    ui_max = 0.8;
    ui_step = 0.01;
> = 0.65;

uniform int skyline_width <
    ui_label = "Ширина скайлайна (в строках)";
    ui_tooltip = "Количество строк подряд, которые будут затемнены (0 отключает скайлайны)";
    ui_type = "slider";
    ui_min = 0;
    ui_max = 10;
    ui_step = 1;
> = 1;

uniform float skyline_block_coeff <
    ui_label = "Коэффициент блокировки скайлайна";
    ui_tooltip = "Коэффициент, на который умножается яркость строк, перекрытых маской (0 = полное обнуление, 1 = без изменений)";
    ui_type = "slider";
    ui_min = 0.0;
    ui_max = 1.0;
    ui_step = 0.01;
> = 0.0;

uniform float crt_gamma <
    ui_label = "Гамма CRT";
    ui_tooltip = "Типичная гамма CRT-монитора (2.2–2.5)";
    ui_type = "slider";
    ui_min = 0.8;
    ui_max = 2.8;
    ui_step = 0.01;
> = 0.9;

uniform float K <
    ui_label = "Capacitance K";
    ui_tooltip = "Color.C*K";
    ui_type = "slider";
    ui_min = 0.0;
    ui_max = 30000.0;
    ui_step = 100.0;
> = 15000.0;

uniform float C_r < ui_label = "Capacitance R (pF)"; ui_min = 1.0; ui_max = 100.0; ui_step = 1.0; > = 20.0;
uniform float C_g < ui_label = "Capacitance G (pF)"; ui_min = 1.0; ui_max = 100.0; ui_step = 1.0; > = 20.0;
uniform float C_b < ui_label = "Capacitance B (pF)"; ui_min = 1.0; ui_max = 100.0; ui_step = 1.0; > = 20.0;
uniform float mask_step_mm < ui_label = "Shadow mask pitch (mm)"; ui_min = 0.1; ui_max = 1.0; ui_step = 0.01; > = 0.28;
uniform int rc_effect_level < ui_label = "RC Lookahead (pixels)"; ui_min = 1; ui_max = BUFFER_WIDTH; ui_step = 1; > = 64;

// Параметры послесвечения
uniform float FPS < ui_type = "slider"; ui_min = 1.0; ui_max = 180.0; ui_step = 1.0; > = 180.0;
uniform float PersistenceR < ui_type = "drag"; ui_min = 0.01; ui_max = 1.0; ui_step = 0.01; > = 0.01;
uniform float PersistenceG < ui_type = "drag"; ui_min = 0.01; ui_max = 1.0; ui_step = 0.01; > = 0.01;
uniform float PersistenceB < ui_type = "drag"; ui_min = 0.01; ui_max = 1.0; ui_step = 0.01; > = 0.01;
uniform float InputGain     < ui_type = "drag"; ui_min = 0.0; ui_max = 2.0; ui_step = 0.01; > = 1.0;
uniform float OutputGain    < ui_type = "drag"; ui_min = 0.0; ui_max = 5.0; ui_step = 0.01; > = 1.60;
uniform float ResetThreshold< ui_type = "drag"; ui_min = 0.0; ui_max = 1.0; ui_step = 0.01; > = 1.0;
uniform float glow_threshold <
    ui_label = "Glow Threshold";
    ui_tooltip = "Линейная яркость, выше которой включается свечение";
    ui_type = "drag"; ui_min = 0.0; ui_max = 2.0; ui_step = 0.01;
> = 0.13;
uniform float glow_strength <
    ui_label = "Glow Strength";
    ui_tooltip = "Интенсивность свечения (аддитивно, не влияет на накопление)";
    ui_type = "drag"; ui_min = 0.0; ui_max = 2.0; ui_step = 0.01;
> = 1.13;
uniform float glow_radius <
    ui_label = "Glow Radius (PSF sigma)";
    ui_tooltip = "Радиус рассеяния свечения (в единицах PSF)";
    ui_type = "slider"; ui_min = 0.1; ui_max = 3.0; ui_step = 0.05;
> = 1.2;

uniform float Phase = 0.0;

// === ВСПОМОГАТЕЛЬНЫЕ ФУНКЦИИ ===
float3 simulateRCResponse(float2 baseCoord, sampler2D inputSampler, float pixel_dt, float3 tau, int N)
{
    float3 I_real;
    float2 firstCoord = baseCoord - float2(N, 0) * BUFFER_RCP_WIDTH;
    if (firstCoord.x < 0.0)
        I_real = float3(0.0, 0.0, 0.0);
    else
        I_real = tex2D(inputSampler, firstCoord).rgb;
    float3 alpha = 1.0 - exp(-pixel_dt / max(tau, 1e-12));
    for (int i = -N + 1; i <= 0; i++)
    {
        float2 coord = baseCoord + float2(i, 0) * BUFFER_RCP_WIDTH;
        float3 I_target = (coord.x < 0.0) ? float3(0.0, 0.0, 0.0) : tex2D(inputSampler, coord).rgb;
        I_real = I_real + (I_target - I_real) * alpha;
    }
    return I_real;
}

float4 Pass_FlipPhase(float4 vpos : SV_Position, float2 texcoord : TEXCOORD0) : SV_Target
{
    float current = tex2D(PhaseSampler, float2(0.5, 0.5)).r;
    float phase = (current > 0.5) ? 0.0 : 1.0;
    return float4(phase, 0, 0, 1);
}
float4 Pass_CopyPhase(float4 vpos : SV_Position, float2 texcoord : TEXCOORD0) : SV_Target
{
    float p = tex2D(PhaseTempSampler, float2(0.5, 0.5)).r;
    return float4(p, 0, 0, 1);
}

// --- blur functions ---
float3 computeHexBlur(sampler2D input_sampler, float2 texcoord, float2 texsize, float sigma_psf)
{
    float2 texel_size = float2(BUFFER_RCP_WIDTH, BUFFER_RCP_HEIGHT);
    float3 center = tex2D(input_sampler, texcoord).rgb;
    float3 block[9];
    block[0] = tex2D(input_sampler, texcoord + float2(-1, -1) * texel_size).rgb;
    block[1] = tex2D(input_sampler, texcoord + float2( 0, -1) * texel_size).rgb;
    block[2] = tex2D(input_sampler, texcoord + float2( 1, -1) * texel_size).rgb;
    block[3] = tex2D(input_sampler, texcoord + float2(-1,  0) * texel_size).rgb;
    block[4] = center;
    block[5] = tex2D(input_sampler, texcoord + float2( 1,  0) * texel_size).rgb;
    block[6] = tex2D(input_sampler, texcoord + float2(-1,  1) * texel_size).rgb;
    block[7] = tex2D(input_sampler, texcoord + float2( 0,  1) * texel_size).rgb;
    block[8] = tex2D(input_sampler, texcoord + float2( 1,  1) * texel_size).rgb;
    float2 hex_offsets[6] = {
        float2(1.0, 0.0),
        float2(-1.0, 0.0),
        float2(0.5, 0.866),
        float2(-0.5, 0.866),
        float2(0.5, -0.866),
        float2(-0.5, -0.866)
    };
    float3 hex_values[6];
    for (int i = 0; i < 6; i++)
    {
        float u = hex_offsets[i].x;
        float v = hex_offsets[i].y;
        float y_sq = v / (sqrt(3.0) / 2.0);
        float x_sq = u + 0.5 * (frac(y_sq * 0.5) > 0.5 ? 1 : 0);
        float2 sq_coord = float2(x_sq + 1.0, y_sq + 1.0);
        float2 f = frac(sq_coord);
        float2 i_coord = floor(sq_coord);
        int2 i0 = clamp(int2(i_coord.x, i_coord.y), int2(0, 0), int2(2, 2));
        int2 i1 = clamp(i0 + int2(1, 1), int2(0, 0), int2(2, 2));
        float3 I00 = block[i0.y * 3 + i0.x];
        float3 I10 = block[i0.y * 3 + i1.x];
        float3 I01 = block[i1.y * 3 + i0.x];
        float3 I11 = block[i1.y * 3 + i1.x];
        hex_values[i] = lerp(lerp(I00, I10, f.x), lerp(I01, I11, f.x), f.y);
    }
    float w_neighbor_psf = exp(-1.0 / (2.0 * sigma_psf * sigma_psf));
    float3 neighbor_sum = hex_values[0] + hex_values[1] + hex_values[2] + hex_values[3] + hex_values[4] + hex_values[5];
    float3 total_neighbor_contribution = w_neighbor_psf * neighbor_sum;
    float w_center = 1.0;
    float total_weight = w_center + 6 * w_neighbor_psf;
    return (w_center * center + total_neighbor_contribution) / total_weight;
}

float3 graphBasedBlur2Level(sampler2D input_sampler, float2 texcoord, float2 texsize, float sigma_psf)
{
    float2 texel_size = float2(BUFFER_RCP_WIDTH, BUFFER_RCP_HEIGHT);
    float2 hex_offsets[6] = {
        float2(1.0, 0.0),
        float2(-1.0, 0.0),
        float2(0.5, 0.866),
        float2(-0.5, 0.866),
        float2(0.5, -0.866),
        float2(-0.5, -0.866)
    };
    float3 blurred_neighbors[6];
    for (int i = 0; i < 6; i++) {
        float u = hex_offsets[i].x;
        float v = hex_offsets[i].y;
        float y_sq = v / (sqrt(3.0) / 2.0);
        float x_sq = u + 0.5 * (frac(y_sq * 0.5) > 0.5 ? 1 : 0);
        float2 local_texcoord = texcoord + float2(x_sq * texel_size.x, y_sq * texel_size.y);
        blurred_neighbors[i] = computeHexBlur(input_sampler, local_texcoord, texsize, sigma_psf);
    }
    float3 center = tex2D(input_sampler, texcoord).rgb;
    float w_blurred_neighbor_psf = exp(-1.0 / (2.0 * sigma_psf * sigma_psf));
    float w_center_2 = 1.0;
    float3 total_blurred_neighbor_contribution = w_blurred_neighbor_psf * (
        blurred_neighbors[0] + blurred_neighbors[1] + blurred_neighbors[2] +
        blurred_neighbors[3] + blurred_neighbors[4] + blurred_neighbors[5]
    );
    float total_weight_2 = w_center_2 + 6 * w_blurred_neighbor_psf;
    float3 normalized_blur_2 = (w_center_2 * center + total_blurred_neighbor_contribution) / total_weight_2;
    return saturate(normalized_blur_2);
}

// === ПРОХОДЫ ===

// RC: читает source, пишет в tmpB
float4 PassRC_FromSource(float4 vpos : SV_Position, float2 texcoord : TexCoord) : SV_Target
{
    const float R_out = 100.0;
    float pixel_dt = 1.0 / (FPS * BUFFER_HEIGHT);
    float3 tau = R_out * float3(C_r*K, C_g*K, C_b*K) * 1e-12;
    float3 rc_result = simulateRCResponse(texcoord, sourceSampler, pixel_dt, tau, rc_effect_level);
    return float4(rc_result, 1.0);
}

// Маска: читает tmpB, пишет в tmpA
float4 applyShadowMaskToTmp(float2 texcoord, float local_phase_offset)
{
    float frame_parity = tex2D(PhaseSampler, float2(0.5, 0.5)).r;
    float base_shift = frame_parity * float(skyline_width);
    float total_phase = base_shift + local_phase_offset;
    float3 rc_masked = tex2D(tmpBSampler, texcoord).rgb;
    float3 modifiedColor_linear = rc_masked;

    if (skyline_width > 0) {
        float pixel_y = texcoord.y * BUFFER_HEIGHT;
        float cycle_pos = frac((pixel_y + total_phase) / (2.0 * float(skyline_width)) + 0.5);
        float scaled_pos = cycle_pos * (2.0 * float(skyline_width));
        int cycle_row = int(floor(scaled_pos));
        bool is_skyline_row = (cycle_row < skyline_width);
        if (is_skyline_row) {
            modifiedColor_linear *= skyline_block_coeff;
        } else {
            modifiedColor_linear = modifiedColor_linear * (1.0 - mask_brightness_loss) * pre_boost;
        }
    } else {
        modifiedColor_linear = modifiedColor_linear * (1.0 - mask_brightness_loss) * pre_boost;
    }
    return float4(saturate(modifiedColor_linear), 1.0);
}

float4 Pass2_MaskField0(float4 pos : SV_Position, float2 texcoord : TEXCOORD0) : SV_Target
{
    return applyShadowMaskToTmp(texcoord, 0.0);
}
float4 Pass2_MaskField1(float4 pos : SV_Position, float2 texcoord : TEXCOORD0) : SV_Target
{
    return applyShadowMaskToTmp(texcoord, float(skyline_width));
}

// InterBlur: читает tmpA, пишет в tmpB
float4 Pass_InterBlur_Field(float4 pos : SV_Position, float2 texcoord : TEXCOORD0) : SV_Target
{
    float2 texsize = float2(BUFFER_WIDTH, BUFFER_HEIGHT);
    float3 blurred = graphBasedBlur2Level(tmpASampler, texcoord, texsize, max(inter_blur, 0.001));
    return float4(blurred, 1.0);
}

// Обновление истории: поле 0 → AccumA, поле 1 → AccumB
float4 Pass_Update_Field0(float4 vpos : SV_Position, float2 texcoord : TexCoord) : SV_Target
{
    float3 current = tex2D(tmpBSampler, texcoord).rgb;
    float3 history = tex2D(AccumBSampler, texcoord).rgb;
    float dt = 1.0 / FPS;
    float3 tau = float3(PersistenceR, PersistenceG, PersistenceB);
    float3 decayed = history * exp(-dt / max(tau, 0.001));
    float avg_brightness = dot(current, float3(0.2126, 0.7152, 0.0722));
    float3 new_history = (avg_brightness > ResetThreshold)
        ? current * InputGain
        : decayed + current * InputGain;
    return float4(min(new_history, 10.0), avg_brightness);
}

float4 Pass_Update_Field1(float4 vpos : SV_Position, float2 texcoord : TexCoord) : SV_Target
{
    float3 current = tex2D(tmpBSampler, texcoord).rgb;
    float3 history = tex2D(AccumASampler, texcoord).rgb;
    float dt = 1.0 / FPS;
    float3 tau = float3(PersistenceR, PersistenceG, PersistenceB);
    float3 decayed = history * exp(-dt / max(tau, 0.001));
    float avg_brightness = dot(current, float3(0.2126, 0.7152, 0.0722));
    float3 new_history = (avg_brightness > ResetThreshold)
        ? current * InputGain
        : decayed + current * InputGain;
    return float4(min(new_history, 10.0), avg_brightness);
}

// Состаривание между полями (после поля 0)
float4 Pass_PartialDecay(float4 vpos : SV_Position, float2 texcoord : TexCoord) : SV_Target
{
    float3 history = tex2D(AccumASampler, texcoord).rgb;
    float dt_half = 0.5 / FPS;
    float3 alphas = exp(-dt_half / max(float3(PersistenceR, PersistenceG, PersistenceB), 0.001));
    return float4(history * alphas, 1.0);
}

// Финальный вывод — читает AccumB (после поля 1)
float4 Pass7_DisplayWithHighQualityGlow(float4 vpos : SV_Position, float2 texcoord : TexCoord) : SV_Target
{
    float3 final_linear = tex2D(AccumBSampler, texcoord).rgb;
    float3 bright = max(0.0, final_linear - glow_threshold);
    bright = pow(bright, 1.6);
    float2 texel = float2(BUFFER_RCP_WIDTH, BUFFER_RCP_HEIGHT);
    const float near_radius = 5.0;
    const float far_radius = 25.0;
    const float near_weight = 0.8;
    const float far_weight = 0.3;
    float3 near_glow = 0.0;
    float near_sum = 0.0;
    for (int dy = -2; dy <= 2; dy++)
    for (int dx = -2; dx <= 2; dx++)
    {
        float d2 = float(dx*dx + dy*dy);
        float w = exp(-d2 / (2.0 * near_radius * near_radius / 4.0));
        float3 sample2 = tex2D(AccumBSampler, texcoord + float2(dx, dy) * texel).rgb;
        near_glow += max(0.0, sample2 - glow_threshold) * w;
        near_sum += w;
    }
    near_glow = (near_glow / max(near_sum, 1e-5)) * near_weight;
    float3 far_glow = 0.0;
    float far_sum = 0.0;
    const int R = 3;
    for (int dy = -R; dy <= R; dy++)
    for (int dx = -R; dx <= R; dx++)
    {
        float3 sample2 = tex2D(AccumBSampler, texcoord + float2(dx, dy) * texel * (far_radius / R)).rgb;
        far_glow += max(0.0, sample2 - glow_threshold);
        far_sum += 1.0;
    }
    far_glow = (far_glow / max(far_sum, 1e-5)) * far_weight;
    float3 glow = (near_glow + far_glow) * glow_strength;
    float glow_lum = dot(glow, float3(0.25, 0.65, 0.1));
    glow = lerp(glow, glow_lum.xxx, 0.3);
    float3 display_linear = (final_linear + glow) * OutputGain;
    float3 display_srgb = pow(saturate(display_linear), 1.0 / crt_gamma);
    return float4(display_srgb, 1.0);
}

// === ТЕХНИКА ===
technique ShadowCRT
{
    // === Поле 0 ===
    pass RC_Field0          { VertexShader = PostProcessVS; PixelShader = PassRC_FromSource;       RenderTarget = tmpB; }
    pass Mask_Field0        { VertexShader = PostProcessVS; PixelShader = Pass2_MaskField0;        RenderTarget = tmpA; }
    pass InterBlur_Field0   { VertexShader = PostProcessVS; PixelShader = Pass_InterBlur_Field;    RenderTarget = tmpB; }
    pass Update_Field0      { VertexShader = PostProcessVS; PixelShader = Pass_Update_Field0;      RenderTarget = AccumA; }

    // === Состаривание между полями ===
    pass PartialDecay       { VertexShader = PostProcessVS; PixelShader = Pass_PartialDecay;       RenderTarget = AccumB; }

    // === Поле 1 ===
    pass RC_Field1          { VertexShader = PostProcessVS; PixelShader = PassRC_FromSource;       RenderTarget = tmpB; }
    pass Mask_Field1        { VertexShader = PostProcessVS; PixelShader = Pass2_MaskField1;        RenderTarget = tmpA; }
    pass InterBlur_Field1   { VertexShader = PostProcessVS; PixelShader = Pass_InterBlur_Field;    RenderTarget = tmpB; }
    pass Update_Field1      { VertexShader = PostProcessVS; PixelShader = Pass_Update_Field1;      RenderTarget = AccumB; }

    // === Вывод ===
    pass DisplayWithPSFGlow { VertexShader = PostProcessVS; PixelShader = Pass7_DisplayWithHighQualityGlow; }

    // === Фаза ===
    pass FlipPhase   { VertexShader = PostProcessVS; PixelShader = Pass_FlipPhase;   RenderTarget = PhaseFlagTemp; }
    pass CopyPhase   { VertexShader = PostProcessVS; PixelShader = Pass_CopyPhase;   RenderTarget = PhaseFlag; }
}