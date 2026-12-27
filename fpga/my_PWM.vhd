-- =============================================================================
--  my_PWM.vhd - NGHỊCH LƯU ĐỘC LẬP BA PHA SPWM, MẠCH LÁI CỔNG CHỦ ĐỘNG (AGD)
--               QUY MÔ PHÒNG THÍ NGHIỆM (100 V) - 1 FILE, 15 CGD + 1 AGD
-- =============================================================================
--  Thiết bị : Cyclone IV E EP4CE6E22C8 (board của Quartus\SPWM_5kHz_really_
--             latest_final2), clock vào 50 MHz (PIN_24)
--  Tệp đi kèm: my_PWM.qsf (gán chân), my_PWM.sdc, inv_pll.v (PLL 50 -> 100 MHz).
--  Bản trước (KEY0 bật/tắt, 16 chế độ DIP): my_PWM_KEY0_16mode.vhd.bak
--
--  ĐIỀU KHIỂN BẰNG CÔNG TẮC GẠT (không dùng nút nhấn)
--  ---------------------------------------------------------------------------
--   SW_RUN (PIN_76): CHẠY / DỪNG (mức). '1' = chạy, '0' = dừng ngay, mọi van
--                  khóa. Sau khi nạp FPGA phải thấy SW_RUN ở vị trí DỪNG một lần
--                  rồi mới chạy được -> nạp lúc đang ở vị trí chạy KHÔNG tự chạy.
--   Switch[3..0] (PIN_85/98/100/103): CHẾ ĐỘ MẠCH LÁI, chốt khi đang DỪNG.
--                  0000      = AGD (lịch đổi Rg theo giai đoạn chuyển mạch)
--                  0001..1111 = CGD với mã EN = chính giá trị Switch (bảng [1].5),
--                              giữ Rg suốt sườn rồi về 1111 (0,97 Ohm).
--   LED[3..0]    : = not Switch (như board mẫu).
--
--  Điểm làm việc khớp với mô phỏng LTspice 24.1.9
--  FINAL\NghichLuu3Pha_LTspice\INV3P_SiC_lab.asc (2026-12-09):
--     Vdc 100 V | tải sao 3 x (50 Ohm + 17 mH) | fo 400 Hz | fsw 20 kHz
--     m 0,9 | thời gian chết 300 ns | khóa cổng ở 0 V (không có nguồn âm)
--     (FPGA hiện dùng thời gian chết 2000 ns, xem DT_NS - khác mô phỏng)
--     -> dòng pha đỉnh 0,684 A, Pout 34,4 W, P mỗi điện trở ~11,5 W
--     CGD 32,2 Ohm : Vds đỉnh 188,8 V, Id đỉnh 5,22 A, Ploss 0,28 W
--     AGD          : Vds đỉnh 103,7 V, Id đỉnh 2,34 A, Ploss 0,38 W
--     (CGD 151 Ohm chưa mô phỏng trong nghịch lưu.)
--
--  CẤU TRÚC FILE
--  ---------------------------------------------------------------------------
--   [1] package inv_cfg  : TOÀN BỘ THÔNG SỐ NGƯỜI DÙNG ĐƯỢC SỬA.
--   [2] entity inv_runctl: SW_RUN -> khử dội -> chạy/dừng (có khóa khi nạp).
--   [3] entity spwm3     : sóng mang tam giác + 3 sin lệch 120 độ + so sánh
--                          + thời gian chết -> 6 lệnh van.
--   [4] entity agd_ch    : mạch lái 1 van theo kiểu active_gate_4bit +
--                          in_delay_4bit của board mẫu.
--   [5] entity my_PWM    : top-level, PLL, nối các khối với chân FPGA.
--
--  SƠ ĐỒ KHỐI (mọi khối chạy clk_100 = PLL c0 100 MHz, 10 ns/chu kỳ)
--  ---------------------------------------------------------------------------
--   clock_50 --> PLL --clk_100--+--> spwm3 --hu,lu,hv,lv,hw,lw--> 6 x agd_ch
--                  locked       |      ^ run                      |  gd_in1..6
--   SW_RUN ------------------> inv_runctl                        |  gd_EN1..6
--   Switch[3..0] --(chốt khi đang DỪNG)--> mode -----------------+
--
--  KÊNH MẠCH LÁI (như my_PWM.bdf của board mẫu)
--   Kênh 1 gd_in1/gd_EN1 : van trên pha U   Kênh 2 gd_in2/gd_EN2 : van dưới pha U
--   Kênh 3 gd_in3/gd_EN3 : van trên pha V   Kênh 4 gd_in4/gd_EN4 : van dưới pha V
--   Kênh 5 gd_in5/gd_EN5 : van trên pha W   Kênh 6 gd_in6/gd_EN6 : van dưới pha W
--
--  AN TOÀN
--   * Dừng / chưa khóa PLL: mọi van khóa (IN = 0000, EN = 1111).
--   * Khởi động mềm: m tăng từ 0 lên M trong RAMP_MS.
--   * Khóa liên động trong spwm3: hai van cùng pha không bao giờ cùng = 1.
--   * Kiểm tra lúc biên dịch: công suất tải, m <= 1, clock chia hết 2*fsw,
--     lịch AGD nằm trong cửa sổ đếm.
-- =============================================================================


-- =============================================================================
-- [1] PACKAGE CẤU HÌNH - CHỈ SỬA Ở ĐÂY
-- =============================================================================
library ieee;
use ieee.std_logic_1164.all;
use ieee.math_real.all;

package inv_cfg is

  -- ---------------------------------------------------------------------------
  -- [1].1 ĐIỂM LÀM VIỆC VÀ TẢI
  -- ---------------------------------------------------------------------------
  -- !!! AN TOÀN: V_DC_V PHẢI BẰNG ĐIỆN ÁP DC BUS THỰC TẾ (chỉ dùng để kiểm tra
  --     công suất tải lúc biên dịch). Lịch AGD được mô phỏng ở 100 V.
  constant V_DC_V      : real    := 100.0;  -- điện áp DC bus          [V]
  constant R_LOAD_OHM  : real    := 50.0;   -- điện trở tải mỗi pha    [Ohm]
  constant L_LOAD_MH   : real    := 17.0;   -- điện cảm tải mỗi pha    [mH]
  constant P_R_MAX_W   : real    := 500.0;  -- định mức điện trở tải   [W]

  constant FO_HZ       : natural := 400;    -- tần số ra               [Hz]
  constant FSW_HZ      : natural := 20000;  -- tần số sóng mang        [Hz]
  constant M_PERMIL    : natural := 900;    -- chỉ số điều biên x 1000 (0,9)
  constant DT_NS       : natural := 2000;   -- thời gian chết [ns] (bội số 10)
                                            -- (cũ 300 -> 1500 -> 2000 ns; đủ cho
                                            --  sườn khóa chậm nhất: CGD 151 Ohm)
  constant RAMP_MS     : natural := 100;    -- khởi động mềm 0 -> m     [ms]

  constant Z_LOAD_OHM  : real := sqrt(R_LOAD_OHM**2 +
                                 (2.0*MATH_PI*real(FO_HZ)*L_LOAD_MH*1.0E-3)**2);
  constant I_PK_A      : real := real(M_PERMIL)/1000.0 * V_DC_V / 2.0 / Z_LOAD_OHM;
  constant P_R_W       : real := I_PK_A**2 * R_LOAD_OHM / 2.0;

  -- ---------------------------------------------------------------------------
  -- [1].2 CÔNG TẮC CHẠY/DỪNG (SW_RUN, PIN_76)
  -- ---------------------------------------------------------------------------
  constant RUN_LEVEL   : std_logic := '1';  -- mức SW_RUN = CHẠY
                                            -- (gạt mà ngược: đổi thành '0')
  constant SW_DEB_MS   : natural := 10;     -- khử dội công tắc      [ms]

  -- ---------------------------------------------------------------------------
  -- [1].3 PHẦN CỨNG MẠCH LÁI (mỗi kênh 4 nhánh, mỗi nhánh 1 IC IXDD609)
  -- ---------------------------------------------------------------------------
  -- GIẢ ĐỊNH: cả 6 kênh lắp giống kênh pha U.
  --   Nhánh | Điện trở lắp | + R ra IC ~1 Ohm      bit EN: 3 = D, 2 = C,
  --     A   |   0 Ohm      |     1 Ohm                     1 = B, 0 = A
  --     B   |  68 Ohm      |    69 Ohm
  --     C   | 100 Ohm      |   101 Ohm
  --     D   | 150 Ohm      |   151 Ohm
  --   Nhánh có EN = 1 được nối vào cổng, các nhánh được chọn mắc SONG SONG:
  --     1111 = 0,97 | 1110 = 32,2 | 0100 = 101 | 1000 = 151 Ohm
  subtype code_t is std_logic_vector(3 downto 0);
  constant C_1    : code_t := "1111";  -- 0,97 Ohm: kẹp cổng khi van đứng yên
  constant C_32   : code_t := "1110";  -- 32,2 Ohm: B // C // D
  constant C_101  : code_t := "0100";  -- 101 Ohm : C
  constant C_151  : code_t := "1000";  -- 151 Ohm : D

  -- ---------------------------------------------------------------------------
  -- [1].4 ĐỊNH THỜI MẠCH LÁI (kiểu active_gate_4bit + in_delay_4bit)
  -- ---------------------------------------------------------------------------
  -- Mỗi sườn lệnh van: mã EN đổi theo từng đoạn 10 ns kể từ sườn; IN đi theo
  -- mã (MỞ: IN = mã, KHÓA: IN = not mã) và bị trễ IN_DELAY_NS so với EN để bù
  -- đường EN chậm hơn đường IN của IXDD609 -> EN và IN tới đầu ra IC cùng lúc.
  -- Vì vậy mốc t trong lịch (tính từ sườn đầu ra IC) = số đoạn x 10 ns.
  constant SLOT_NS     : natural := 10;
  constant IN_DELAY_NS : natural := 30;  -- chưa đo trên board (datasheet 25-35 ns)
  constant NSEG        : natural := 128; -- đếm tối đa 1280 ns cho mỗi sườn

  -- ---------------------------------------------------------------------------
  -- [1].5 16 CHẾ ĐỘ (Switch[3..0])
  -- ---------------------------------------------------------------------------
  --   Sườn MỞ  : on_pre  đến t2, on_mid  đến t3, sau đó steady
  --   Sườn KHÓA: off_pre đến t6, off_mid đến t7, sau đó steady
  type sched_ns_t is record
    on_pre  : code_t;  t2 : natural;  on_mid  : code_t;  t3 : natural;
    off_pre : code_t;  t6 : natural;  off_mid : code_t;  t7 : natural;
    steady  : code_t;
  end record;
  type tab_ns_t is array (0 to 15) of sched_ns_t;
  type flag_t   is array (0 to 15) of boolean;

  -- CGD: giữ mã c trong hold_ns ở cả hai sườn, sau đó về 1111 (như board mẫu).
  -- hold_ns phải dài hơn toàn bộ sườn chuyển mạch (ƯỚC LƯỢNG ~8 ns/Ohm, tối
  -- thiểu 300 ns, chưa đo). Ngắn quá thì cuối sườn chạy ở 0,97 Ohm.
  -- Mỗi dòng CGD: (mã, giữ, mã, giữ, mã, giữ, mã, giữ, C_1)


  -- Switch = mã EN (D C B A). Nhánh A (1 Ohm) có mặt thì Rg ~ 1 Ohm.
  -- Vds đột biến nhỏ nhất ở Rg lớn: 151 > 101 > 69 > 60,5 > 47,4 > 41 > 32,2.
  constant SCHED_NS : tab_ns_t := (
    -- AGD: Mở  32,2 Ohm 0-30 ns | 151 Ohm 30-150 ns | 0,97 Ohm
    --      Khóa 32,2 Ohm 0-40 ns | 101 Ohm 40-110 ns | 0,97 Ohm
     0 => (C_32,    30, C_151,  150, C_32,   40, C_101,  110, C_1),
     --         mã      giữ [ns]       Rg ngoài
     1 => ("0001", 300,"0001", 300,"0001", 300,"0001", 300,C_1),   --   1,00 Ohm  A
     2 => ("0010", 560,"0010", 560,"0010", 560,"0010", 560,C_1),   --  69,0  Ohm  B
     3 => ("0011", 300,"0011", 300,"0011", 300,"0011", 300,C_1),   --   0,99 Ohm  A // B
     4 => ("0100", 810,"0100", 810,"0100", 810,"0100", 810,C_1),   -- 101    Ohm  C
     5 => ("0101", 300,"0101", 300,"0101", 300,"0101", 300,C_1),   --   0,99 Ohm  A // C
     6 => ("0110", 330,"0110", 330,"0110", 330,"0110", 330,C_1),   --  41,0  Ohm  B // C
     7 => ("0111", 300,"0111", 300,"0111", 300,"0111", 300,C_1),   --   0,98 Ohm  A // B // C
     8 => ("1000",1210,"1000",1210,"1000",1210,"1000",1210,C_1),   -- 151    Ohm  D
     9 => ("1001", 300,"1001", 300,"1001", 300,"1001", 300,C_1),   --   0,99 Ohm  A // D
    10 => ("1010", 380,"1010", 380,"1010", 380,"1010", 380,C_1),   --  47,4  Ohm  B // D
    11 => ("1011", 300,"1011", 300,"1011", 300,"1011", 300,C_1),   --   0,98 Ohm  A // B // D
    12 => ("1100", 490,"1100", 490,"1100", 490,"1100", 490,C_1),   --  60,5  Ohm  C // D
    13 => ("1101", 300,"1101", 300,"1101", 300,"1101", 300,C_1),   --   0,98 Ohm  A // C // D
    14 => ("1110", 300,"1110", 300,"1110", 300,"1110", 300,C_1),   --  32,2  Ohm  B // C // D
    15 => ("1111", 300,"1111", 300,"1111", 300,"1111", 300,C_1)    --   0,97 Ohm  A // B // C // D
  );
  constant MODE_VALID : flag_t := (others => true);

end package inv_cfg;


-- =============================================================================
-- [2] inv_runctl - SW_RUN -> CHẠY/DỪNG (clock 100 MHz)
-- =============================================================================
-- Đồng bộ 2 tầng + khử dội. SW_RUN ở mức RUN_LEVEL = muốn chạy.
--   * Chưa khóa PLL hoặc công tắc ở vị trí DỪNG: run = '0'; ghi nhận "đã thấy
--     vị trí dừng" (armed).
--   * Công tắc sang vị trí CHẠY: chỉ chạy nếu armed = '1' và chế độ hợp lệ.
--     Nếu không, phải gạt về DỪNG rồi gạt lại.
library ieee;
use ieee.std_logic_1164.all;
use work.inv_cfg.all;

entity inv_runctl is
  generic (
    DEBOUNCE_CYC : positive
  );
  port (
    clk     : in  std_logic;
    ready   : in  std_logic;   -- PLL đã khóa
    sw      : in  std_logic;   -- SW_RUN thô (PIN_76)
    mode_ok : in  std_logic;   -- '1' = chế độ đã chốt hợp lệ
    run     : out std_logic    -- '1' = nghịch lưu đang chạy
  );
end entity inv_runctl;

architecture rtl of inv_runctl is
  signal s_meta, s_sync : std_logic := '0';
  signal want    : std_logic := '0';  -- mức đã khử dội, '1' = vị trí CHẠY
  signal deb_cnt : natural range 0 to DEBOUNCE_CYC := 0;
  signal seen    : std_logic := '0';  -- đã có mức khử dội đầu tiên
  signal armed   : std_logic := '0';
  signal run_r   : std_logic := '0';
begin
  process (clk)
    variable s : std_logic;
  begin
    if rising_edge(clk) then
      if sw = RUN_LEVEL then s := '1'; else s := '0'; end if;
      s_meta <= s;  s_sync <= s_meta;

      if s_sync /= want or seen = '0' then
        if deb_cnt = DEBOUNCE_CYC then
          want <= s_sync;  seen <= '1';  deb_cnt <= 0;
        else
          deb_cnt <= deb_cnt + 1;
        end if;
      else
        deb_cnt <= 0;
      end if;

      if ready = '0' or seen = '0' then
        run_r <= '0';  armed <= '0';
      elsif want = '0' then                   -- vị trí DỪNG
        run_r <= '0';  armed <= '1';
      elsif run_r = '0' then                  -- vị trí CHẠY, đang dừng
        if armed = '1' and mode_ok = '1' then run_r <= '1'; end if;
        armed <= '0';
      end if;
    end if;
  end process;

  run <= run_r;
end architecture rtl;


-- =============================================================================
-- [3] spwm3 - SPWM ba pha + thời gian chết (clock 100 MHz)
-- =============================================================================
--  Sóng mang: bộ đếm lên/xuống 0..CMAX..0, CMAX = f_clk / (2*fsw) = 2500
--             -> chu kỳ 2*CMAX = 5000 chu kỳ = 50 us (20 kHz), tam giác đối xứng
--  Sóng chuẩn: ref_x = HALF + m * HALF * sin(theta_x), HALF = CMAX/2
--             theta_u = theta, theta_v = theta - 120 độ, theta_w = theta + 120 độ
--             (cùng quy ước với Bra/Brb/Brc trong INV3P_SiC_lab.asc)
--  Lấy mẫu đều bất đối xứng: ref được cập nhật ở mỗi đỉnh và đáy sóng mang
--             (40 kHz -> 100 mẫu/chu kỳ 400 Hz). Góc theta dùng bộ tích lũy pha
--             30 bit (DDS): mỗi lần lấy mẫu cộng PH_INC = fo/(2*fsw) * 2^30.
--             Bảng sin 1024 điểm tính sẵn lúc biên dịch (math_real).
--  So sánh:   s_x = '1' (van trên dẫn) khi ref_x > sóng mang.
--  Thời gian chết: lệnh MỞ của mỗi van bị trễ DT_CYC chu kỳ sau khi s_x đổi
--             mức; lệnh KHÓA không trễ. Khe hở giữa hai van = DT = 300 ns
--             (LTspice chia đều DT/2 cho hai sườn; khe hở như nhau).
--  Khởi động mềm: m tăng từ 0 lên M_PERMIL/1000 trong RAMP_MS.
--  run = '0': mọi lệnh = 0, xóa góc pha và m.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use ieee.math_real.all;
use work.inv_cfg.all;

entity spwm3 is
  generic (
    CLK_HZ : natural
  );
  port (
    clk : in  std_logic;
    run : in  std_logic;
    hu, lu, hv, lv, hw, lw : out std_logic  -- lệnh van (trên/dưới) đã có DT
  );
end entity spwm3;

architecture rtl of spwm3 is

  constant CMAX    : natural := CLK_HZ / (2 * FSW_HZ);           -- 2500
  constant HALF    : natural := CMAX / 2;                        -- 1250
  constant DT_CYC  : natural := DT_NS * (CLK_HZ / 1000000) / 1000; -- 30
  constant M_Q14   : natural := (M_PERMIL * 16384 + 500) / 1000; -- 14746
  constant RAMP_DIV: natural := (RAMP_MS * (CLK_HZ / 1000)) / M_Q14; -- chu kỳ/bậc

  constant ACC_W   : natural := 30;
  constant PH_INC  : natural := natural(round(real(FO_HZ) / (2.0 * real(FSW_HZ))
                                              * 2.0**ACC_W));
  constant PH_120  : natural := natural(round(2.0**ACC_W / 3.0));
  constant LUT_W   : natural := 10;                              -- 1024 điểm

  type lut_t is array (0 to 2**LUT_W - 1) of integer range -HALF to HALF;
  function make_lut return lut_t is
    variable r : lut_t;
  begin
    for i in r'range loop
      r(i) := integer(round(real(HALF) *
                            sin(2.0 * MATH_PI * real(i) / real(2**LUT_W))));
    end loop;
    return r;
  end function;
  constant SIN_LUT : lut_t := make_lut;

  subtype ref_t is integer range 0 to CMAX;

  signal car      : natural range 0 to CMAX := 0;   -- sóng mang
  signal up_dir   : std_logic := '1';
  signal samp     : std_logic := '0';               -- '1' tại đỉnh / đáy
  signal samp_d1, samp_d2, samp_d3, samp_d4 : std_logic := '0';
  signal acc      : unsigned(ACC_W - 1 downto 0) := (others => '0');
  signal ix_u, ix_v, ix_w : unsigned(LUT_W - 1 downto 0) := (others => '0');
  signal su, sv, sw : integer range -HALF to HALF := 0; -- ngõ ra ROM sin
  signal su_r, sv_r, sw_r : signed(15 downto 0) := (others => '0'); -- sau ROM
  signal pu, pv, pw : signed(31 downto 0) := (others => '0');       -- sau bộ nhân
  signal ref_u, ref_v, ref_w : ref_t := HALF;
  signal m_cur    : natural range 0 to M_Q14 := 0;
  signal ramp_cnt : natural range 0 to RAMP_DIV := 0;
  signal s_u, s_v, s_w : std_logic := '0';          -- '1' = van trên dẫn
  signal s_u_d, s_v_d, s_w_d : std_logic := '0';
  signal dtc_u, dtc_v, dtc_w : natural range 0 to DT_CYC := 0;

  -- ref = HALF + (sin * m) / 2^14   (m dạng Q14; |p| <= 1250 * 14746)
  function scale (p : signed(31 downto 0)) return ref_t is
  begin
    return HALF + to_integer(shift_right(p, 14));
  end function;

begin

  -- Đọc bảng sin: process riêng, không reset -> Quartus suy ra ROM M9K
  process (clk)
  begin
    if rising_edge(clk) then
      su <= SIN_LUT(to_integer(ix_u));
      sv <= SIN_LUT(to_integer(ix_v));
      sw <= SIN_LUT(to_integer(ix_w));
    end if;
  end process;

  process (clk)
    variable a_v, a_w : unsigned(ACC_W - 1 downto 0);
  begin
    if rising_edge(clk) then
      if run = '0' then
        car <= 0;  up_dir <= '1';  samp <= '0';
        samp_d1 <= '0';  samp_d2 <= '0';  samp_d3 <= '0';  samp_d4 <= '0';
        acc <= (others => '0');
        ix_u <= (others => '0');  ix_v <= (others => '0');  ix_w <= (others => '0');
        ref_u <= HALF;  ref_v <= HALF;  ref_w <= HALF;
        m_cur <= 0;  ramp_cnt <= 0;
        s_u <= '0';  s_v <= '0';  s_w <= '0';
        s_u_d <= '0';  s_v_d <= '0';  s_w_d <= '0';
        dtc_u <= 0;  dtc_v <= 0;  dtc_w <= 0;
        hu <= '0';  lu <= '0';  hv <= '0';  lv <= '0';  hw <= '0';  lw <= '0';
      else
        -- ---- sóng mang tam giác ----------------------------------------
        samp <= '0';
        if up_dir = '1' then
          if car = CMAX - 1 then up_dir <= '0';  samp <= '1'; end if;
          car <= car + 1;
        else
          if car = 1 then up_dir <= '1';  samp <= '1'; end if;
          car <= car - 1;
        end if;

        -- ---- khởi động mềm ---------------------------------------------
        if m_cur < M_Q14 then
          if ramp_cnt = RAMP_DIV then
            ramp_cnt <= 0;  m_cur <= m_cur + 1;
          else
            ramp_cnt <= ramp_cnt + 1;
          end if;
        end if;

        -- ---- lấy mẫu sin tại đỉnh/đáy ------------------------------------
        -- Ống 5 tầng (địa chỉ, ROM, thanh ghi, nhân, cộng), mỗi tầng 1 chu kỳ
        -- để đạt 100 MHz ở góc chậm 85 C. ref đổi 50 ns sau đỉnh/đáy sóng
        -- mang (rất nhỏ so với 25 us nửa chu kỳ).
        samp_d1 <= samp;
        samp_d2 <= samp_d1;  samp_d3 <= samp_d2;  samp_d4 <= samp_d3;
        if samp = '1' then
          acc  <= acc + PH_INC;
          a_v  := acc - PH_120;
          a_w  := acc + PH_120;
          ix_u <= acc(ACC_W - 1 downto ACC_W - LUT_W);
          ix_v <= a_v(ACC_W - 1 downto ACC_W - LUT_W);
          ix_w <= a_w(ACC_W - 1 downto ACC_W - LUT_W);
        end if;
        su_r <= to_signed(su, 16);  sv_r <= to_signed(sv, 16);  sw_r <= to_signed(sw, 16);
        pu <= su_r * to_signed(m_cur, 16);
        pv <= sv_r * to_signed(m_cur, 16);
        pw <= sw_r * to_signed(m_cur, 16);
        if samp_d4 = '1' then             -- pu/pv/pw đã ứng với mẫu mới
          ref_u <= scale(pu);
          ref_v <= scale(pv);
          ref_w <= scale(pw);
        end if;

        -- ---- so sánh ---------------------------------------------------
        if ref_u > car then s_u <= '1'; else s_u <= '0'; end if;
        if ref_v > car then s_v <= '1'; else s_v <= '0'; end if;
        if ref_w > car then s_w <= '1'; else s_w <= '0'; end if;

        -- ---- thời gian chết: đếm chu kỳ kể từ lần s_x đổi mức gần nhất ---
        s_u_d <= s_u;  s_v_d <= s_v;  s_w_d <= s_w;
        if s_u /= s_u_d then dtc_u <= 0; elsif dtc_u < DT_CYC then dtc_u <= dtc_u + 1; end if;
        if s_v /= s_v_d then dtc_v <= 0; elsif dtc_v < DT_CYC then dtc_v <= dtc_v + 1; end if;
        if s_w /= s_w_d then dtc_w <= 0; elsif dtc_w < DT_CYC then dtc_w <= dtc_w + 1; end if;

        -- van chỉ được MỞ khi lệnh đã ổn định đủ DT_CYC chu kỳ;
        -- khóa liên động: hai van cùng pha không bao giờ cùng = 1
        if s_u = s_u_d and dtc_u = DT_CYC then
          hu <= s_u;  lu <= not s_u;
        else
          hu <= '0';  lu <= '0';
        end if;
        if s_v = s_v_d and dtc_v = DT_CYC then
          hv <= s_v;  lv <= not s_v;
        else
          hv <= '0';  lv <= '0';
        end if;
        if s_w = s_w_d and dtc_w = DT_CYC then
          hw <= s_w;  lw <= not s_w;
        else
          hw <= '0';  lw <= '0';
        end if;
      end if;
    end if;
  end process;

end architecture rtl;


-- =============================================================================
-- [4] agd_ch - mạch lái cổng chủ động cho MỘT van (clock 100 MHz)
-- =============================================================================
-- Theo active_gate_4bit + in_delay_4bit của board mẫu:
-- * Ở mỗi sườn cmd, bộ đếm đoạn chạy từ 0 (10 ns/đoạn); đoạn k dùng mã của
--   mốc t = k*10 ns trong lịch, hết lịch dùng mã steady.
-- * MỞ : gd_EN = mã, IN = 1111   (nhánh được EN kéo cổng LÊN)
--   KHÓA: gd_EN = mã, IN = 0000   (nhánh được EN kéo cổng XUỐNG)
--   Nhánh EN = 0 ở trạng thái cao trở nên IN của nó không có tác dụng.
--   (Board mẫu dùng IN = not mã khi KHÓA: lúc mã đổi sang 1111, nhánh có IN = 1
--    kéo cổng van đang khóa LÊN trong khoảng lệch EN/IN -> van bật lại ~30 ns,
--    làm khe hở giữa hai van chỉ còn ~300 ns. Đã bỏ cách đó, 2026-12-13.)
-- * IN ra chân trễ IN_DELAY_NS so với EN (như in_delay_4bit), cả 6 kênh trễ
--   như nhau -> thời gian chết giữ nguyên.
-- * ready = '0' (đang dừng): IN = 0000, EN = 1111 (4 nhánh kéo cổng xuống).
library ieee;
use ieee.std_logic_1164.all;
use work.inv_cfg.all;

entity agd_ch is
  port (
    clk   : in  std_logic;
    ready : in  std_logic;                     -- = run
    cmd   : in  std_logic;                     -- lệnh van từ spwm3
    mode  : in  natural range 0 to 15;          -- chế độ đã chốt
    gd_in : out std_logic_vector(3 downto 0);
    gd_EN : out std_logic_vector(3 downto 0)
  );
end entity agd_ch;

architecture rtl of agd_ch is

  constant DLY : natural := IN_DELAY_NS / SLOT_NS;   -- 3 chu kỳ

  -- mã ở đoạn seg của một sườn
  function get_pat (s : sched_ns_t; seg : natural; bat : boolean) return code_t is
  begin
    if bat then
      if    seg * SLOT_NS < s.t2 then return s.on_pre;
      elsif seg * SLOT_NS < s.t3 then return s.on_mid;
      else                            return s.steady;
      end if;
    else
      if    seg * SLOT_NS < s.t6 then return s.off_pre;
      elsif seg * SLOT_NS < s.t7 then return s.off_mid;
      else                            return s.steady;
      end if;
    end if;
  end function;

  -- Bảng mã tính sẵn khi tổng hợp: LUT(mode)(sườn)(đoạn), đoạn NSEG = steady
  type seg_lut_t  is array (0 to NSEG) of code_t;
  type dir_lut_t  is array (0 to 1) of seg_lut_t;       -- 0 = khóa, 1 = mở
  type mode_lut_t is array (0 to 15) of dir_lut_t;
  function make_lut return mode_lut_t is
    variable r : mode_lut_t;
  begin
    for m in 0 to 15 loop
      for k in 0 to NSEG - 1 loop
        r(m)(1)(k) := get_pat(SCHED_NS(m), k, true);
        r(m)(0)(k) := get_pat(SCHED_NS(m), k, false);
      end loop;
      r(m)(1)(NSEG) := SCHED_NS(m).steady;
      r(m)(0)(NSEG) := SCHED_NS(m).steady;
    end loop;
    return r;
  end function;
  constant LUT : mode_lut_t := make_lut;

  type pipe_t is array (0 to DLY - 1) of code_t;

  signal cmd_d : std_logic := '0';
  signal dir   : natural range 0 to 1 := 0;
  signal cnt   : natural range 0 to NSEG := NSEG;
  signal in_r  : code_t := "0000";
  signal en_r  : code_t := C_1;
  signal pipe  : pipe_t := (others => "0000");

begin

  -- kiểm tra lúc biên dịch: mọi mốc nằm trong cửa sổ NSEG đoạn
  gen_chk : for i in 0 to 15 generate
    assert SCHED_NS(i).t3 <= NSEG * SLOT_NS and SCHED_NS(i).t7 <= NSEG * SLOT_NS
      report "Moc t trong SCHED_NS vuot NSEG" severity failure;
  end generate;

  process (clk)
    variable pat : code_t;
  begin
    if rising_edge(clk) then
      if ready = '0' then
        cmd_d <= '0';  dir <= 0;  cnt <= NSEG;
        in_r  <= "0000";  en_r <= C_1;
        pipe  <= (others => "0000");
      else
        -- tầng 1: phát hiện sườn, đếm đoạn (cnt = 0 ngay sau sườn)
        cmd_d <= cmd;
        if cmd /= cmd_d then
          cnt <= 0;
          if cmd = '1' then dir <= 1; else dir <= 0; end if;
        elsif cnt < NSEG then
          cnt <= cnt + 1;
        end if;

        -- tầng 2: tra bảng (trễ 1 chu kỳ, như nhau ở cả 6 kênh)
        pat  := LUT(mode)(dir)(cnt);
        en_r <= pat;
        if dir = 1 then in_r <= "1111"; else in_r <= "0000"; end if;

        -- trễ IN (in_delay_4bit)
        pipe(0) <= in_r;
        for i in 1 to DLY - 1 loop
          pipe(i) <= pipe(i - 1);
        end loop;
      end if;
    end if;
  end process;

  gd_in <= pipe(DLY - 1);   -- in_r trễ thêm DLY chu kỳ so với en_r
  gd_EN <= en_r;

end architecture rtl;


-- =============================================================================
-- [5] my_PWM - top-level
-- =============================================================================
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.inv_cfg.all;

entity my_PWM is
  port (
    clock_50 : in  std_logic;                      -- PIN_24, 50 MHz
    SW_RUN   : in  std_logic;                      -- chạy/dừng (PIN_76)
    Switch   : in  std_logic_vector(3 downto 0);   -- chế độ = mã EN, 0000 = AGD
    LED      : out std_logic_vector(3 downto 0);   -- = not Switch
    gd_in1, gd_EN1 : out std_logic_vector(3 downto 0);  -- U trên
    gd_in2, gd_EN2 : out std_logic_vector(3 downto 0);  -- U dưới
    gd_in3, gd_EN3 : out std_logic_vector(3 downto 0);  -- V trên
    gd_in4, gd_EN4 : out std_logic_vector(3 downto 0);  -- V dưới
    gd_in5, gd_EN5 : out std_logic_vector(3 downto 0);  -- W trên
    gd_in6, gd_EN6 : out std_logic_vector(3 downto 0)   -- W dưới
  );
end entity my_PWM;

architecture rtl of my_PWM is

  constant CLK_HZ  : natural := 100000000;   -- clk_100 = PLL c0
  constant DEB_CYC : positive := SW_DEB_MS * (CLK_HZ / 1000);

  component inv_pll is            -- inv_pll.v
    port (inclk0 : in std_logic; c0 : out std_logic; locked : out std_logic);
  end component;
  signal clk_100    : std_logic;
  signal pll_locked : std_logic;
  signal lock_meta, ready : std_logic := '0';
  signal run        : std_logic;
  signal sw_meta, sw_sync : std_logic_vector(3 downto 0) := "0000";
  signal mode       : natural range 0 to 15 := 0;
  signal mode_ok    : std_logic := '0';
  signal hu, lu, hv, lv, hw, lw : std_logic;

begin

  -- ---- Kiểm tra an toàn khi biên dịch ---------------------------------------
  assert P_R_W <= P_R_MAX_W
    report "Cong suat dien tro tai vuot P_R_MAX_W: giam V_DC_V hoac m"
    severity failure;
  assert M_PERMIL <= 1000
    report "M_PERMIL > 1000: qua dieu che" severity failure;
  assert CLK_HZ mod (2 * FSW_HZ) = 0
    report "f_clk phai chia het cho 2*fsw" severity failure;
  assert (DT_NS mod 10) = 0 and DT_NS >= 100
    report "DT_NS phai la boi so 10 ns va >= 100 ns" severity failure;
  assert IN_DELAY_NS mod SLOT_NS = 0 and IN_DELAY_NS >= SLOT_NS
    report "IN_DELAY_NS phai la boi so 10 ns, >= 10 ns" severity failure;

  -- ---- PLL: 50 MHz -> 100 MHz -----------------------------------------------
  u_pll : inv_pll
    port map (inclk0 => clock_50, c0 => clk_100, locked => pll_locked);

  process (clk_100)
  begin
    if rising_edge(clk_100) then
      lock_meta <= pll_locked;
      ready     <= lock_meta;
    end if;
  end process;

  -- ---- Chế độ: đồng bộ, chỉ chốt khi đang DỪNG ------------------------------
  process (clk_100)
  begin
    if rising_edge(clk_100) then
      sw_meta <= Switch;
      sw_sync <= sw_meta;
      if run = '0' then
        mode <= to_integer(unsigned(sw_sync));
        if MODE_VALID(to_integer(unsigned(sw_sync))) then mode_ok <= '1';
        else mode_ok <= '0'; end if;
      end if;
    end if;
  end process;

  -- ---- Chạy/dừng ------------------------------------------------------------
  u_run : entity work.inv_runctl
    generic map (DEBOUNCE_CYC => DEB_CYC)
    port map (clk => clk_100, ready => ready, sw => SW_RUN,
              mode_ok => mode_ok, run => run);

  -- ---- SPWM ba pha ----------------------------------------------------------
  u_spwm : entity work.spwm3
    generic map (CLK_HZ => CLK_HZ)
    port map (clk => clk_100, run => run,
              hu => hu, lu => lu, hv => hv, lv => lv, hw => hw, lw => lw);

  -- ---- 6 kênh mạch lái ------------------------------------------------------
  u_ch1 : entity work.agd_ch port map (clk_100, run, hu, mode, gd_in1, gd_EN1);
  u_ch2 : entity work.agd_ch port map (clk_100, run, lu, mode, gd_in2, gd_EN2);
  u_ch3 : entity work.agd_ch port map (clk_100, run, hv, mode, gd_in3, gd_EN3);
  u_ch4 : entity work.agd_ch port map (clk_100, run, lv, mode, gd_in4, gd_EN4);
  u_ch5 : entity work.agd_ch port map (clk_100, run, hw, mode, gd_in5, gd_EN5);
  u_ch6 : entity work.agd_ch port map (clk_100, run, lw, mode, gd_in6, gd_EN6);

  LED <= not Switch;

end architecture rtl;
