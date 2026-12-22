import 'package:flutter/material.dart';

/// 全应用统一图标表：同一套 Material Rounded 填充家族，按「山野语义」命名。
/// 禁止在页面里直接散写 Icons.xxx / CupertinoIcons.xxx，统一从这里取，
/// 保证整套图标的圆角、填充风格与户外气质一致。
class AppIcons {
  const AppIcons._();

  // 山野与户外语义
  static const IconData mountain = Icons.terrain_rounded;
  static const IconData contour = Icons.terrain_rounded;
  static const IconData elevation = Icons.terrain_rounded;
  static const IconData profile = Icons.show_chart_rounded;
  static const IconData kilometer = Icons.straighten_rounded;
  static const IconData route = Icons.route_rounded;
  static const IconData explore = Icons.explore_rounded;
  static const IconData hiking = Icons.hiking_rounded;
  static const IconData forest = Icons.forest_rounded;
  static const IconData camp = Icons.cabin_rounded;
  static const IconData campfire = Icons.local_fire_department_rounded;
  static const IconData ascent = Icons.trending_up_rounded;
  static const IconData landscape = Icons.landscape_rounded;

  // 首页入口与导航
  static const IconData importTrack = Icons.upload_file_rounded;
  static const IconData favorite = Icons.favorite_rounded;
  static const IconData favoriteBorder = Icons.favorite_border_rounded;
  static const IconData favoriteBroken = Icons.heart_broken_rounded;
  static const IconData search = Icons.search_rounded;
  static const IconData close = Icons.close_rounded;
  static const IconData settings = Icons.settings_rounded;
  static const IconData back = Icons.arrow_back_rounded;
  static const IconData forward = Icons.arrow_forward_rounded;
  static const IconData chevronRight = Icons.chevron_right_rounded;
  static const IconData expandMore = Icons.expand_more_rounded;
  static const IconData sort = Icons.swap_vert_rounded;
  static const IconData more = Icons.more_horiz_rounded;
  static const IconData up = Icons.keyboard_arrow_up_rounded;
  static const IconData heading = Icons.navigation_rounded;

  // 轨迹操作
  static const IconData refresh = Icons.refresh_rounded;
  static const IconData download = Icons.download_rounded;
  static const IconData downloads = Icons.download_rounded;
  static const IconData exportGpx = Icons.file_download_rounded;
  static const IconData share = Icons.share_rounded;
  static const IconData offline = Icons.cloud_download_rounded;
  static const IconData offlineDone = Icons.cloud_done_rounded;
  static const IconData delete = Icons.delete_rounded;
  static const IconData fullscreen = Icons.fullscreen_rounded;
  static const IconData layers = Icons.layers_rounded;
  static const IconData navigation = Icons.navigation_rounded;
  static const IconData reverse = Icons.swap_horiz_rounded;
  static const IconData location = Icons.location_on_rounded;
  static const IconData myLocation = Icons.my_location_rounded;
  // 适应轨迹：轨迹路径图标，和“全屏”的方框箭头区分开
  static const IconData fitTrack = Icons.route_rounded;

  // 原生数据补充（下降 / 最低海拔 / 平均速度 / 点数 / 标注点 / 互动）
  static const IconData descent = Icons.trending_down_rounded;
  static const IconData minElevation = Icons.vertical_align_bottom_rounded;
  static const IconData speed = Icons.speed_rounded;
  static const IconData trackPoints = Icons.scatter_plot_rounded;
  static const IconData marker = Icons.flag_rounded;
  static const IconData comment = Icons.chat_bubble_rounded;
  static const IconData collect = Icons.bookmark_rounded;
  static const IconData like = Icons.thumb_up_rounded;
  static const IconData difficulty = Icons.local_fire_department_rounded;

  // 内容与占位
  static const IconData photo = Icons.photo_rounded;
  static const IconData photoLibrary = Icons.photo_library_rounded;
  static const IconData thumb = Icons.image_rounded;
  static const IconData grid = Icons.grid_view_rounded;
  static const IconData date = Icons.calendar_month_rounded;
  static const IconData clock = Icons.access_time_filled_rounded;

  // 账号与状态
  static const IconData person = Icons.person_rounded;
  static const IconData account = Icons.account_circle_rounded;
  static const IconData phone = Icons.phone_rounded;
  static const IconData lock = Icons.lock_rounded;
  static const IconData shield = Icons.verified_user_rounded;
  static const IconData eye = Icons.visibility_rounded;
  static const IconData eyeOff = Icons.visibility_off_rounded;
  static const IconData error = Icons.error_rounded;
  static const IconData warning = Icons.warning_rounded;
  static const IconData check = Icons.check_circle_rounded;
  static const IconData wifiOff = Icons.wifi_off_rounded;

  // 天气（同一填充家族）
  static const IconData sunny = Icons.wb_sunny_rounded;
  static const IconData partlyCloudy = Icons.wb_cloudy_rounded;
  static const IconData cloudy = Icons.cloud_rounded;
  static const IconData drizzle = Icons.grain_rounded;
  static const IconData rain = Icons.water_drop_rounded;
  static const IconData snow = Icons.ac_unit_rounded;
  static const IconData wind = Icons.air_rounded;
  static const IconData thunder = Icons.thunderstorm_rounded;
}
