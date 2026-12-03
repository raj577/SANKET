import styles from "./startup-splash.module.css";

export function StartupSplash() {
  return (
    <div className={styles.splash} aria-hidden="true">
      <div className={styles.panel}>
        <strong>Market Picks</strong>
        <svg viewBox="0 0 320 138">
          <path className={styles.grid} d="M8 30H312M8 58H312M8 86H312M8 114H312M42 18V122M102 18V122M162 18V122M222 18V122M282 18V122" />
          <path className={styles.area} d="M8 105 35 93 63 98 90 71 119 77 148 54 178 64 204 48 231 54 257 34 283 39 312 21V122H8Z" />
          <path className={styles.trace} pathLength="1" d="M8 105 35 93 63 98 90 71 119 77 148 54 178 64 204 48 231 54 257 34 283 39 312 21" />
          <circle className={styles.tip} cx="312" cy="21" r="4" />
        </svg>
      </div>
    </div>
  );
}
